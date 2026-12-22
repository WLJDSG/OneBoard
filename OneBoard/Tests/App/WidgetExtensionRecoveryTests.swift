import Darwin
import XCTest
@testable import OneBoardKit

final class WidgetExtensionRecoveryTests: XCTestCase {
    func testOnlyAnOlderMappingAtExactlyTheInstalledPathIsRetired() {
        typealias Identity = WidgetExtensionRecovery.FileIdentity
        let installed = Identity(path: "/App/Widgets", device: 10, inode: 20)
        XCTAssertTrue(installed.supersedes(Identity(path: installed.path, device: 10, inode: 18)))
        XCTAssertFalse(installed.supersedes(installed))
        XCTAssertFalse(installed.supersedes(Identity(path: "/Other/Widgets", device: 10, inode: 18)))
        XCTAssertFalse(installed.supersedes(Identity(path: installed.path, device: 12, inode: 18)))
        XCTAssertFalse(installed.supersedes(Identity(path: installed.path, device: 10, inode: 0)))
    }

    func testRunningExecutableMatchesDiskAndInvalidProcessIsIgnored() throws {
        XCTAssertNil(WidgetExtensionRecovery.executableMapping(pid: 0))
        let live = try XCTUnwrap(WidgetExtensionRecovery.executableMapping(pid: getpid()))
        var file = stat()
        XCTAssertEqual(stat(live.path, &file), 0)
        XCTAssertEqual(file.st_ino, live.inode)
        XCTAssertEqual(UInt64(truncatingIfNeeded: file.st_dev), live.device)
    }

    func testCurrentUserProcessLookupRequiresAnExactName() throws {
        var name = [CChar](repeating: 0, count: 256)
        XCTAssertGreaterThan(proc_name(getpid(), &name, UInt32(name.count)), 0)
        let process = String(cString: name)
        XCTAssertTrue(WidgetExtensionRecovery.processIDs(named: process).contains(getpid()))
        XCTAssertFalse(WidgetExtensionRecovery.processIDs(named: process + "-other").contains(getpid()))
    }
}
