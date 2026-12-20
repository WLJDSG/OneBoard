import XCTest
@testable import OneBoardKit

final class AppUpdateInstallerTests: XCTestCase {
    #if !ONEBOARD_MAC_APP_STORE
    func testReplaceAndRelaunchScriptEnforcesSingleInstanceAndGracefulEscalation() {
        let script = AppUpdateInstaller.makeReplaceAndRelaunchScript()

        XCTAssertTrue(script.contains("kill -TERM \"$PID\""))
        XCTAssertTrue(script.contains("kill -KILL \"$PID\""))
        XCTAssertTrue(script.contains("rm -rf \"$STAGED\""))
        XCTAssertTrue(script.contains("/usr/bin/open \"$TARGET\""))
        XCTAssertFalse(script.contains("/usr/bin/open -n"))
    }

    #endif

    func testParseSHA256HexExtractsLowercaseDigest() {
        let digest = String(repeating: "A1", count: 32)
        let parsed = AppUpdateInstaller.parseSHA256Hex(from: "  \(digest)  OneBoard.dmg\n")
        XCTAssertEqual(parsed, digest.lowercased())
    }

    func testIsInPlaceReplaceSupportedRejectsVolumesAndBuildDirectories() {
        XCTAssertFalse(AppUpdateInstaller.isInPlaceReplaceSupported(targetAppURL: URL(fileURLWithPath: "/Volumes/OneBoard/OneBoard.app")))
        XCTAssertFalse(AppUpdateInstaller.isInPlaceReplaceSupported(targetAppURL: URL(fileURLWithPath: "/Users/test/Repo/.build/OneBoard.app")))
        XCTAssertFalse(AppUpdateInstaller.isInPlaceReplaceSupported(targetAppURL: URL(fileURLWithPath: "/Applications/OneBoard")))
    }
}
