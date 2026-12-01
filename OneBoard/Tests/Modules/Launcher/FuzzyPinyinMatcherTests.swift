import XCTest
@testable import OneBoardKit

final class FuzzyPinyinMatcherTests: XCTestCase {
    func testWeChatMatchesChineseFullPinyinPrefixInitialsAndEnglish() {
        let entries = [
            SearchIndexEntry(text: "微信"),
            SearchIndexEntry(text: "WeChat"),
        ]

        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "微信", against: entries), 0)
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "微", against: entries), 0)
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "信", against: entries), 0)
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "weixin", against: entries), 0)
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "weix", against: entries), 0)
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "wx", against: entries), 0)
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "wechat", against: entries), 0)
        XCTAssertEqual(FuzzyPinyinMatcher.matchScore(query: "xyznotfound", against: entries), 0)
    }

    func testEnglishCamelCaseInitialsMatch() {
        let entries = [SearchIndexEntry(text: "Visual Studio Code")]
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "vsc", against: entries), 0)
        XCTAssertGreaterThan(FuzzyPinyinMatcher.matchScore(query: "code", against: entries), 0)
    }

    func testFrecencyBoostsFrequentlyUsedMatch() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let entry = SearchIndexEntry(text: "微信")
        let base = FuzzyPinyinMatcher.matchScore(query: "wx", against: [entry])
        let boosted = FuzzyPinyinMatcher.combinedScore(
            matchScore: base,
            useCount: 12,
            lastUsedAt: now.addingTimeInterval(-120),
            now: now
        )
        XCTAssertGreaterThan(boosted, base)
    }
}
