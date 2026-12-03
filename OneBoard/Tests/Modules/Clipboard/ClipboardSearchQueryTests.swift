@testable import OneBoardKit
import XCTest

final class ClipboardSearchQueryTests: XCTestCase {
    private let clause = "(clipboard_history.plainText LIKE ? COLLATE NOCASE OR clipboard_history.ocrText LIKE ? COLLATE NOCASE)"

    func testChineseSearchUsesSubstringLikePattern() {
        let plan = ClipboardSearchQuery.plan(for: "测试")

        XCTAssertEqual(plan.sqlPredicate, clause)
        XCTAssertEqual(plan.arguments, ["%测试%", "%测试%"])
    }

    func testWhitespaceSeparatedSearchRequiresEveryTermAsSubstring() {
        let plan = ClipboardSearchQuery.plan(for: "18 测试 通过")

        XCTAssertEqual(plan.sqlPredicate, [clause, clause, clause].joined(separator: " AND "))
        XCTAssertEqual(plan.arguments, ["%18%", "%18%", "%测试%", "%测试%", "%通过%", "%通过%"])
    }
}
