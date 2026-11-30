import Foundation
import AppKit
@testable import OneBoardKit
import XCTest

final class FinderFileCreationTests: XCTestCase {
    func testFinderProxyMenuRetainsCommandThroughTagOnly() throws {
        let commands = FinderMenuCommands()
        let first = try XCTUnwrap(FinderFileCreationRequest(directoryURL: URL(fileURLWithPath: "/tmp/first"), kind: .txt).commandURL)
        let second = try XCTUnwrap(FinderFileCreationRequest(directoryURL: URL(fileURLWithPath: "/tmp/second"), kind: .txt).commandURL)
        let firstTag = commands.insert(first)
        _ = commands.insert(second)
        let proxyItem = NSMenuItem(title: "文本文档", action: nil, keyEquivalent: "")
        proxyItem.tag = firstTag
        XCTAssertNil(proxyItem.representedObject)
        XCTAssertEqual(commands.command(for: proxyItem.tag), first)
        XCTAssertNil(commands.command(for: 0))
    }

    func testMenuDirectoryDoesNotRequireExtensionFileAccess() throws {
        // Finder 可以提供 URL，但扩展对该目录没有 stat 权限；不能将它当作文件取父目录。
        let target = URL(fileURLWithPath: "/Users/example/private-folder/项目 & #1", isDirectory: false)
        let context = FinderMenuContext(targetedURL: target)
        XCTAssertEqual(context.directoryURL?.path, target.path)
        let request = FinderFileCreationRequest(directoryURL: try XCTUnwrap(context.directoryURL), kind: .txt)
        XCTAssertEqual(FinderFileCreationRequest(commandURL: try XCTUnwrap(request.commandURL))?.directoryURL.path, target.path)
    }

    func testMissingMenuContextNeverFallsBackToDesktop() {
        XCTAssertNil(FinderMenuContext(targetedURL: nil).directoryURL)
        XCTAssertNil(FinderMenuContext(targetedURL: URL(string: "https://example.com")).directoryURL)
    }

    func testExtensionTargetsItsOwnHostDespiteDuplicateBundleIDs() {
        let extensionURL = URL(fileURLWithPath: "/Applications/OneBoard.app/Contents/PlugIns/OneBoardFinderSync.appex")
        XCTAssertEqual(FinderMenuContext.hostApplication(for: extensionURL)?.path, "/Applications/OneBoard.app")
        XCTAssertNil(FinderMenuContext.hostApplication(for: URL(fileURLWithPath: "/tmp/invalid.appex")))
    }

    func testCustomExtensionsValidateAndRoundTrip() throws {
        let kind = try XCTUnwrap(FinderFileKind(rawValue: "vue"))
        let request = FinderFileCreationRequest(directoryURL: URL(fileURLWithPath: "/tmp"), kind: kind)
        XCTAssertEqual(FinderFileCreationRequest(commandURL: try XCTUnwrap(request.commandURL))?.kind, kind)
        for invalid in ["", "../txt", "a/b", "a\\b", "..", "txt\n"] {
            XCTAssertNil(FinderFileKind(rawValue: invalid))
        }
        XCTAssertNotNil(FinderFileKind(rawValue: "md"))
    }
    func testCreatingThroughDesktopSymlinkWritesToCloudDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cloudDesktop = root.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Desktop")
        try FileManager.default.createDirectory(at: cloudDesktop, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let desktop = root.appendingPathComponent("Desktop")
        try FileManager.default.createSymbolicLink(at: desktop, withDestinationURL: cloudDesktop)
        for kind in FinderFileKind.allCases {
            let file = try FinderFileCreator.create(kind: kind, in: desktop.resolvingSymlinksInPath())
            XCTAssertEqual(file.deletingLastPathComponent(), cloudDesktop.standardizedFileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testFinderCommandRoundTripsProtectedDirectoryWithoutWritingInExtension() throws {
        let directory = URL(fileURLWithPath: "/Users/example/Desktop/办公", isDirectory: true)
        let request = FinderFileCreationRequest(directoryURL: directory, kind: .txt)

        let commandURL = try XCTUnwrap(request.commandURL)
        let decoded = try XCTUnwrap(FinderFileCreationRequest(commandURL: commandURL))

        XCTAssertEqual(decoded.directoryURL, directory)
        XCTAssertEqual(decoded.kind, .txt)
    }

    func testFinderTerminalCommandRoundTripsCurrentDirectory() throws {
        let directory = URL(fileURLWithPath: "/Users/example/办公/项目", isDirectory: true)
        let commandURL = try XCTUnwrap(FinderTerminalRequest(directoryURL: directory).commandURL)
        let decoded = try XCTUnwrap(FinderTerminalRequest(commandURL: commandURL))
        XCTAssertEqual(decoded.directoryURL, directory)
        XCTAssertEqual(commandURL.host, "open-terminal")
    }

    func testFinderManagedDirectoriesCoverRootAndDesktop() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let directories = FinderFileCreationRequest.managedDirectories(homeURL: home)
        let iCloudRoot = home
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let iCloudDesktop = home
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Desktop", isDirectory: true)

        XCTAssertTrue(directories.contains(URL(fileURLWithPath: "/", isDirectory: true)))
        XCTAssertTrue(directories.contains(home.appendingPathComponent("Desktop", isDirectory: true)))
        XCTAssertTrue(directories.contains(iCloudRoot))
        XCTAssertTrue(directories.contains(iCloudDesktop))
    }

    func testFinderExtensionSharesFileTypePreferencesWithMainApp() throws {
        let testsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let entitlementsURL = testsDirectory
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("FinderSync/OneBoardFinderSync.entitlements")
        let data = try Data(contentsOf: entitlementsURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        let groups = try XCTUnwrap(plist["com.apple.security.application-groups"] as? [String])
        let homeExceptions = try XCTUnwrap(
            plist["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
        )

        XCTAssertTrue(groups.contains("group.com.oneboard.mac"))
        XCTAssertTrue(homeExceptions.contains("/Desktop/"))
        XCTAssertTrue(homeExceptions.contains("/Library/Mobile Documents/com~apple~CloudDocs/"))
        XCTAssertTrue(homeExceptions.contains("/Library/Mobile Documents/com~apple~CloudDocs/Desktop/"))
        XCTAssertNil(plist["com.apple.security.temporary-exception.files.home-relative-path.read-only"])
    }

    func testCreatorWritesUniqueTextFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("oneboard-finder-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = try FinderFileCreator.create(kind: .txt, in: root)
        let second = try FinderFileCreator.create(kind: .txt, in: root)

        XCTAssertEqual(first.lastPathComponent, "未命名.txt")
        XCTAssertEqual(second.lastPathComponent, "未命名 1.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }
}
