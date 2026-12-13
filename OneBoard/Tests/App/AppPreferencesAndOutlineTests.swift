import AppKit
import XCTest
@testable import OneBoardKit

final class AppPreferencesAndOutlineTests: XCTestCase {
    func testLanguagesTranslateInterfaceButPreserveUnknownContent() {
        XCTAssertEqual(L10n.translate("App 设置", language: "en"), "App Settings")
        XCTAssertEqual(L10n.translate("剪贴板", language: "zh-Hant"), "剪貼板")
        XCTAssertEqual(L10n.translate("App 设置", language: "zh-Hans"), "App 设置")
        XCTAssertEqual(L10n.translate("my-provider-key", language: "en"), "my-provider-key")
        XCTAssertEqual(L10n.format("完成：%@", "软件 %@ $1"), "完成：软件 %@ $1")
    }

    func testEnglishFormatPlaceholdersMatchSource() {
        for (key, value) in L10n.english {
            XCTAssertEqual(key.components(separatedBy: "%@").count, value.components(separatedBy: "%@").count, key)
        }
    }
}
