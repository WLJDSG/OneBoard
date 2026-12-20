import XCTest
@testable import OneBoardMobile

final class MobilePairingTests: XCTestCase {
    func testAcceptsOnlyLocalCodeOrRecognizedQR() {
        let code = "abcde1234567890fabcde1234567890f"
        XCTAssertEqual(MobilePairCode.parse(code), code)
        XCTAssertEqual(MobilePairCode.parse("oneboard-remote:v1:" + code.uppercased()), code)
        for invalid in [code + "0", String(code.dropFirst()), "oneboard-remote:v2:" + code,
                        code + "\n", "https://example.invalid/" + code, String(repeating: "ａ", count: 32),
                        String(repeating: "g", count: 32)] {
            XCTAssertNil(MobilePairCode.parse(invalid))
        }
    }

    func testShortcutSelectionAndOrder() {
        XCTAssertEqual(MobileShortcut.list("paste,undo,unknown,paste"), [.paste, .undo])
        XCTAssertEqual(MobileShortcut.list(""), [])
        XCTAssertEqual(MobileShortcut.copy.keys, [55, 8])
        XCTAssertEqual(MobileShortcut.redo.keys, [56, 55, 6])
    }
}
