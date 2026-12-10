@testable import OneBoardTextTools
import AppKit
import SwiftUI
import XCTest
@testable import OneBoardKit

final class CryptoEditorLifecycleTests: XCTestCase {
    @MainActor
    func testLongKeyEditorStaysInsideParametersAcrossCategorySwitches() async throws {
        let model = TextToolsViewModel(tool: .crypto)
        model.key = String(repeating: "abcDEF0123456789", count: 128)
        model.cryptoOperation = .aesEncrypt
        let host = NSHostingView(rootView: TextToolsView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.orderOut(nil); window.contentView = nil }
        func fields(_ view: NSView) -> [NSSecureTextField] {
            (view as? NSSecureTextField).map { [$0] } ?? view.subviews.flatMap(fields)
        }
        for _ in 0..<20 {
            model.tool = .crypto
            model.cryptoOperation = .aesEncrypt
            try await Task.sleep(nanoseconds: 30_000_000)
            host.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(fields(host).first)
            XCTAssertLessThanOrEqual(field.frame.height, 30)
            XCTAssertLessThanOrEqual(field.frame.width, 870)
            window.makeFirstResponder(field)
            let editor = field.currentEditor()
            if let editor {
                let rect = host.convert(editor.bounds, from: editor)
                var visibleRect = rect
                var parent = editor.superview
                while let ancestor = parent, ancestor !== host {
                    if ancestor is NSClipView { visibleRect = visibleRect.intersection(host.convert(ancestor.bounds, from: ancestor)) }
                    parent = ancestor.superview
                }
                XCTAssertTrue(host.bounds.contains(visibleRect), "密钥编辑器可见区域不能越出参数视图：\(visibleRect)，容器 \(host.bounds)")
            }
            model.tool = .json
            try await Task.sleep(nanoseconds: 30_000_000)
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(fields(host).isEmpty)
            if let editor { XCTAssertFalse(window.firstResponder === editor, "切换栏目必须释放旧密钥编辑器") }
        }
    }
}

extension CryptoEditorLifecycleTests {
    @MainActor
    func testRevealAndRemovalDetachTheActiveSecretEditor() throws {
        final class Delegate: NSObject, NSTextFieldDelegate {}
        let delegate = Delegate()
        let container = KeyFieldContainer(frame: NSRect(x: 10, y: 10, width: 240, height: 30))
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let window = NSWindow(contentRect: root.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        root.addSubview(container)
        defer { window.contentView = nil; window.orderOut(nil) }
        for _ in 0..<30 {
            container.configure(text: String(repeating: "k", count: 4096), revealed: false, placeholder: "Key", delegate: delegate)
            container.layoutSubtreeIfNeeded()
            let field = try XCTUnwrap(container.field)
            XCTAssertTrue(field is NSSecureTextField)
            XCTAssertTrue(window.makeFirstResponder(field))
            let editor = try XCTUnwrap(field.currentEditor())
            container.configure(text: "visible", revealed: true, placeholder: "Key", delegate: delegate)
            XCTAssertFalse(window.firstResponder === editor)
            XCTAssertNil(field.currentEditor())
            XCTAssertNil(field.superview)
            XCTAssertFalse(container.field is NSSecureTextField)
            XCTAssertEqual(container.field?.stringValue, "visible")
        }
        let field = try XCTUnwrap(container.field)
        window.makeFirstResponder(field)
        let editor = try XCTUnwrap(field.currentEditor())
        container.removeFromSuperview()
        XCTAssertFalse(window.firstResponder === editor)
        XCTAssertNil(field.delegate)
    }
}
