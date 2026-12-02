import XCTest
@testable import OneBoardKit

final class AppVersionTests: XCTestCase {
    func testParsingStandardAndPrefixedVersions() {
        XCTAssertEqual(AppVersion(parsing: "1.0.1"), AppVersion(major: 1, minor: 0, patch: 1))
        XCTAssertEqual(AppVersion(parsing: "v1.2.3"), AppVersion(major: 1, minor: 2, patch: 3))
        XCTAssertEqual(AppVersion(parsing: "V2.1"), AppVersion(major: 2, minor: 1, patch: 0))
        XCTAssertEqual(AppVersion(parsing: "v3"), AppVersion(major: 3, minor: 0, patch: 0))
        XCTAssertEqual(AppVersion(parsing: "v1.4.2-beta.1"), AppVersion(major: 1, minor: 4, patch: 2))
    }

    func testInvalidVersionsReturnNil() {
        XCTAssertNil(AppVersion(parsing: ""))
        XCTAssertNil(AppVersion(parsing: "abc"))
        XCTAssertNil(AppVersion(parsing: "1.2.3.4"))
        XCTAssertNil(AppVersion(parsing: "1..2"))
    }

    func testVersionComparisonHandlesMultiDigitNumbers() {
        let v102 = AppVersion(major: 1, minor: 0, patch: 2)
        let v1010 = AppVersion(major: 1, minor: 0, patch: 10)
        let v110 = AppVersion(major: 1, minor: 1, patch: 0)

        XCTAssertLessThan(v102, v1010)
        XCTAssertLessThan(v1010, v110)
        XCTAssertEqual(v1010.displayString, "v1.0.10")
    }
}
