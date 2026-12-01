import XCTest
@testable import OneBoardKit

final class InlineToolEvaluatorTests: XCTestCase {
    func testArithmeticEvaluation() {
        XCTAssertEqual(InlineToolEvaluator.evaluateArithmetic("128*4+6"), 518)
        XCTAssertEqual(InlineToolEvaluator.evaluateArithmetic("(10 + 20) / 3"), 10)
        XCTAssertEqual(InlineToolEvaluator.evaluateArithmetic("sqrt(81) + 2^3"), 17)
        XCTAssertNil(InlineToolEvaluator.evaluateArithmetic("10 / 0"))
        XCTAssertNil(InlineToolEvaluator.evaluateArithmetic("12 + "))

        let results = InlineToolEvaluator.evaluate("128*4+6")
        XCTAssertEqual(results.first?.copyValue, "518")
    }

    func testTimestampConversion() {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        let results = InlineToolEvaluator.evaluate("1700000000", timeZone: tz)
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results[0].title.contains("2023-11-15"))

        let nowResults = InlineToolEvaluator.evaluate("now", now: Date(timeIntervalSince1970: 1_700_000_000), timeZone: tz)
        XCTAssertEqual(nowResults.first?.copyValue, "1700000000")
    }

    func testUUIDAndBase64AndURL() {
        let uuidResults = InlineToolEvaluator.evaluate("uuid")
        XCTAssertNotNil(UUID(uuidString: uuidResults.first?.copyValue ?? ""))

        let b64 = InlineToolEvaluator.evaluate("b64 hello")
        XCTAssertEqual(b64.first?.copyValue, "aGVsbG8=")

        let b64d = InlineToolEvaluator.evaluate("b64d aGVsbG8=")
        XCTAssertEqual(b64d.first?.copyValue, "hello")

        let url = InlineToolEvaluator.evaluate("url a b")
        XCTAssertEqual(url.first?.copyValue, "a%20b")
    }

    func testJWTDecoding() {
        let header = Data("{\"alg\":\"HS256\",\"typ\":\"JWT\"}".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let payload = Data("{\"sub\":\"oneboard-user\",\"exp\":1800000000}".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let jwt = "\(header).\(payload).signaturepart"

        let results = InlineToolEvaluator.evaluate(jwt, timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results[0].title.contains("HS256"))
        XCTAssertTrue(results[0].title.contains("oneboard-user"))
    }
}
