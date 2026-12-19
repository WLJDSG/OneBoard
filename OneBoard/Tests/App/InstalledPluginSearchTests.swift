import XCTest
@testable import OneBoardKit

final class InstalledPluginSearchTests: XCTestCase {
    private struct Item: SearchablePlugin {
        let id: String
        let name: String
        let summary: String
        let categoryLabel: String
        let isOfficial: Bool
    }

    private let plugins = [
        Item(id: "com.example.clip", name: "剪贴板", summary: "图片 OCR", categoryLabel: "日常效率", isOfficial: true),
        Item(id: "dev.tools", name: "文本工具", summary: "OCR 识别", categoryLabel: "开发工具", isOfficial: false),
        Item(id: "com.example.capture", name: "截图", summary: "OCR 翻译", categoryLabel: "日常效率", isOfficial: true),
    ]

    func testQueryMatchesVisibleFieldsAndIDWithoutChangingOrder() {
        for (query, expected) in [
            ("剪贴", ["com.example.clip"]),
            ("  oCR\n", ["com.example.clip", "dev.tools", "com.example.capture"]),
            ("开发工具", ["dev.tools"]),
            ("EXAMPLE.CAPTURE", ["com.example.capture"]),
            (" \t", plugins.map(\.id)),
        ] {
            let result = InstalledPluginSearch(text: query).results(in: plugins)
            XCTAssertEqual(result.items.map(\.id), expected, query)
            XCTAssertNil(result.empty)
        }
    }

    func testSourceAndQueryIntersectAndShowingAllSourcesPreservesQuery() {
        var search = InstalledPluginSearch(text: "日常效率", source: .thirdParty)
        let result = search.results(in: plugins)
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.empty, .otherSources(matches: 2))
        search.source = .all
        XCTAssertEqual(search.results(in: plugins).items.map(\.name), ["剪贴板", "截图"])
        search.source = .official
        search.text = "ocr"
        XCTAssertEqual(search.results(in: plugins).items.map(\.name), ["剪贴板", "截图"])
        search.source = .thirdParty
        XCTAssertEqual(search.results(in: plugins).items.map(\.name), ["文本工具"])
    }

    func testNoMatchesOffersClearSearchAndKeepsSource() {
        var search = InstalledPluginSearch(text: "无此插件", source: .thirdParty)
        XCTAssertEqual(search.results(in: plugins).empty, .noMatches)
        search.text = ""
        XCTAssertEqual(search.results(in: plugins).items.map(\.id), ["dev.tools"])
    }

    func testEmptySourceAndEmptyLibraryHaveDifferentRecoveryActions() {
        let search = InstalledPluginSearch(source: .thirdParty)
        XCTAssertEqual(search.results(in: plugins.filter(\.isOfficial)).empty, .otherSources(matches: 2))
        XCTAssertEqual(search.results(in: [Item]()).empty, .noPlugins)
        XCTAssertEqual(InstalledPluginSearch(text: "OCR").results(in: [Item]()).empty, .noPlugins)
    }
}
