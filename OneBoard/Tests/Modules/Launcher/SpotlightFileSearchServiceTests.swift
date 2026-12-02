import AppKit
import XCTest
@testable import OneBoardKit

final class SpotlightFileSearchServiceTests: XCTestCase {
    func testParseFileQueryPrefixesAndModes() {
        let bareF = SpotlightFileSearchService.parseFileQuery("f ")
        XCTAssertTrue(bareF.isPureFileMode)
        XCTAssertFalse(bareF.shouldSearch)

        let finderApp = SpotlightFileSearchService.parseFileQuery("finder")
        XCTAssertFalse(finderApp.isPureFileMode)
        XCTAssertTrue(finderApp.shouldSearch)
        XCTAssertEqual(finderApp.nameTerms, ["finder"])

        let shortMixed = SpotlightFileSearchService.parseFileQuery("a")
        XCTAssertFalse(shortMixed.isPureFileMode)
        XCTAssertFalse(shortMixed.shouldSearch)

        let shortPure = SpotlightFileSearchService.parseFileQuery("f a")
        XCTAssertTrue(shortPure.isPureFileMode)
        XCTAssertTrue(shortPure.shouldSearch)
        XCTAssertEqual(shortPure.nameTerms, ["a"])

        let filePrefixUpper = SpotlightFileSearchService.parseFileQuery("FILE .md 架构")
        XCTAssertTrue(filePrefixUpper.isPureFileMode)
        XCTAssertTrue(filePrefixUpper.shouldSearch)
        XCTAssertEqual(filePrefixUpper.extensionFilters, ["md"])
        XCTAssertEqual(filePrefixUpper.nameTerms, ["架构"])

        let multiKeywordWithExt = SpotlightFileSearchService.parseFileQuery("f pdf 合同")
        XCTAssertTrue(multiKeywordWithExt.isPureFileMode)
        XCTAssertEqual(multiKeywordWithExt.extensionFilters, ["pdf"])
        XCTAssertEqual(multiKeywordWithExt.nameTerms, ["合同"])

        XCTAssertFalse(SpotlightFileSearchService.parseFileQuery("todo 买牛奶").shouldSearch)
        XCTAssertFalse(SpotlightFileSearchService.parseFileQuery("cb test").shouldSearch)
        XCTAssertFalse(SpotlightFileSearchService.parseFileQuery("ai codex").shouldSearch)
        XCTAssertFalse(SpotlightFileSearchService.parseFileQuery("gw home").shouldSearch)
        XCTAssertFalse(SpotlightFileSearchService.parseFileQuery("1+2*3").shouldSearch)
    }

    func testShouldExcludeSensitiveAndBuildPaths() {
        let home = "/Users/tester"

        XCTAssertTrue(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "/Applications/Xcode.app"),
            homePath: home
        ))
        XCTAssertTrue(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "\(home)/Projects/OneBoard/.git/config"),
            homePath: home
        ))
        XCTAssertTrue(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "\(home)/Projects/app/node_modules/pkg/index.js"),
            homePath: home
        ))
        XCTAssertTrue(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "\(home)/Projects/OneBoard/.build/debug/OneBoard"),
            homePath: home
        ))
        XCTAssertTrue(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "\(home)/.zshrc"),
            homePath: home
        ))
        XCTAssertTrue(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "\(home)/Library/Caches/com.apple.foo/cache.db"),
            homePath: home
        ))

        XCTAssertFalse(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "\(home)/Library/Mobile Documents/com~apple~CloudDocs/合同.pdf"),
            homePath: home
        ))
        XCTAssertFalse(SpotlightFileSearchService.shouldExclude(
            url: URL(fileURLWithPath: "\(home)/Documents/OneBoard_设计.md"),
            homePath: home
        ))
    }

    func testFormatRelativeParentPathAndTypeBadge() {
        let home = "/Users/tester"
        XCTAssertEqual(
            SpotlightFileSearchService.formatRelativeParentPath(
                for: URL(fileURLWithPath: "\(home)/notes.txt"),
                homePath: home
            ),
            "~"
        )
        XCTAssertEqual(
            SpotlightFileSearchService.formatRelativeParentPath(
                for: URL(fileURLWithPath: "\(home)/Documents/Work/spec.pdf"),
                homePath: home
            ),
            "~/Documents/Work"
        )

        XCTAssertEqual(
            SpotlightFileSearchService.typeBadge(for: URL(fileURLWithPath: "/tmp/Docs"), isDirectory: true),
            L10n.tr("文件夹")
        )
        XCTAssertEqual(
            SpotlightFileSearchService.typeBadge(for: URL(fileURLWithPath: "/tmp/a.pdf"), isDirectory: false),
            "PDF"
        )
        XCTAssertEqual(
            SpotlightFileSearchService.typeBadge(for: URL(fileURLWithPath: "/tmp/readme.md"), isDirectory: false),
            "Markdown"
        )
    }

    @MainActor
    func testCommandPaletteProvidersPureFileModeAndMixedOrdering() {
        let providers = CommandPaletteProviders()
        let fileEntry = SpotlightFileEntry(
            url: URL(fileURLWithPath: "/Users/tester/Documents/settings_backup.json"),
            displayName: "settings_backup.json",
            relativePath: "~/Documents",
            isDirectory: false,
            typeBadge: "JSON",
            lastUsedDate: Date(),
            contentModificationDate: Date()
        )
        let dummyIcon = NSImage(size: NSSize(width: 16, height: 16))

        let pureResults = providers.search(
            query: "f settings",
            previousFrontmostApp: nil,
            fileResults: [fileEntry],
            isPureFileMode: true,
            fileIconProvider: { _ in dummyIcon },
            dismissPalette: {},
            openLaunchpad: {}
        )
        XCTAssertEqual(pureResults.count, 1)
        XCTAssertEqual(pureResults.first?.kind, .file)
        XCTAssertEqual(pureResults.first?.fileURL, fileEntry.url)

        let mixedResults = providers.search(
            query: "settings",
            previousFrontmostApp: nil,
            fileResults: [fileEntry],
            isPureFileMode: false,
            fileIconProvider: { _ in dummyIcon },
            dismissPalette: {},
            openLaunchpad: {}
        )
        let toolIndex = mixedResults.firstIndex { $0.kind == .oneboardAction }
        let fileIndex = mixedResults.firstIndex { $0.kind == .file }
        XCTAssertNotNil(toolIndex)
        XCTAssertNotNil(fileIndex)
        if let toolIndex, let fileIndex {
            XCTAssertLessThan(toolIndex, fileIndex)
        }
        XCTAssertFalse(mixedResults.contains { $0.kind == .fallback })
    }
}
