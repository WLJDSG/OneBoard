import XCTest
@testable import OneBoardKit

/// 命令面板内联屏幕记忆的触发门禁：自然语言召回，显式前缀命令不参与。
@MainActor
final class CommandPaletteScreenMemoryTests: XCTestCase {
    func testInlineRecallAcceptsNaturalLanguageQueries() {
        XCTAssertTrue(CommandPaletteProviders.shouldSearchScreenMemoryInline("昨天下午红色的报价单"))
        XCTAssertTrue(CommandPaletteProviders.shouldSearchScreenMemoryInline("报价单 2026-Q4"))
        XCTAssertTrue(CommandPaletteProviders.shouldSearchScreenMemoryInline("访达"))
    }

    func testInlineRecallSkipsPrefixesAndShortQueries() {
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("报"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("mem 昨天"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("回忆 报价单"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("port 3000"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("8080"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("todo 买菜"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("tr hello"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("step"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("ai"))
        XCTAssertFalse(CommandPaletteProviders.shouldSearchScreenMemoryInline("? 报价单"))
    }

    func testScreenMemoryPrefixParsing() {
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("mem"), "")
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("回忆"), "")
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("mem 昨天"), "昨天")
        XCTAssertEqual(CommandPaletteProviders.extractScreenMemoryPrefix("回忆 报价单"), "报价单")
        XCTAssertNil(CommandPaletteProviders.extractScreenMemoryPrefix("昨天 报价单"))
    }
}
