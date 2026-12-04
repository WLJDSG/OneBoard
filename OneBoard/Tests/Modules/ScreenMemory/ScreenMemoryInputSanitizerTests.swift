import XCTest
@testable import OneBoardKit

final class ScreenMemoryInputSanitizerTests: XCTestCase {
    func testSanitizesEmailsLongDigitsAndSecrets() {
        let input = "发到 ops@example.com 了，手机号13812345678收一下"
        let out = ScreenMemoryInputSanitizer.sanitize(input)
        XCTAssertFalse(out.contains("ops@example.com"))
        XCTAssertTrue(out.contains("***@***"))
        XCTAssertFalse(out.contains("13812345678"))
        XCTAssertTrue(out.contains("***"))
        // 普通短数字与文字不受影响。
        XCTAssertTrue(out.contains("收一下"))
        XCTAssertTrue(out.contains("了，"))
    }

    func testSanitizesAPIKeysAndTokens() {
        let cases: [(String, String)] = [
            ("key sk-proj-abcdef1234567890 用不了", "sk-proj-abcdef1234567890"),
            ("token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ12 过期", "ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ12"),
            ("AKIAIOSFODNN7EXAMPLE 是示例", "AKIAIOSFODNN7EXAMPLE"),
            ("Bearer abcdef123456 认证头", "Bearer abcdef123456"),
            ("密钥 0123456789abcdef0123456789abcdef 存一下", "0123456789abcdef0123456789abcdef"),
        ]
        for (input, secret) in cases {
            let out = ScreenMemoryInputSanitizer.sanitize(input)
            XCTAssertFalse(out.contains(secret), "应脱敏: \(input)")
        }
    }

    func testPlainTextPassesThrough() {
        let text = "下午三点开会，讨论报价单 v2 修订"
        XCTAssertEqual(ScreenMemoryInputSanitizer.sanitize(text), text)
        XCTAssertEqual(ScreenMemoryInputSanitizer.sanitize(""), "")
    }
}
