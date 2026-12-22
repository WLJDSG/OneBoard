import Foundation
import XCTest
import OneBoardMCPTransport
@testable import OneBoardCore

/// Darwin 的 /var 是符号链接，Foundation 会将规范路径再次缩写。夹具使用物理临时目录。
func mcpTemporaryDirectory() throws -> URL {
    let physical = try XCTUnwrap(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(physical) }
    return URL(fileURLWithFileSystemRepresentation: physical, isDirectory: true, relativeTo: nil)
        .appendingPathComponent(UUID().uuidString)
}

final class MCPClientConfigurationTests: XCTestCase {
    private typealias Config = MCPClientConfiguration
    private let manager = FileManager.default
    private let command = "/Applications/OneBoard.app/Contents/Helpers/OneBoardMCP"
    private let examples: [MCPProfile: String] = [
        .codex: "model = \"fixture\"\r\n[mcp_servers.other]\r\ncommand = \"unrelated-private\"\r\n# 保留\r\n",
        .workbuddy: #"{"outside":"保留","mcpServers":{"other":{"command":"unrelated-private"}}}"#,
        .antigravity: "{\n \"mcpServers\": {\"other\":{\"command\":\"unrelated-private\"}}, \"test\": 3\n}\n",
        .deepseek: "# 保留\n- update:\n    id: other\n    config:\n      command: unrelated-private\n"
    ]
    private var home: URL!

    override func setUpWithError() throws {
        home = try mcpTemporaryDirectory()
        try manager.createDirectory(at: home, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    override func tearDownWithError() throws { if let home { try manager.removeItem(at: home) } }

    private func config(_ profile: MCPProfile, path: String? = nil) throws -> Config {
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let paths = ["debug", "release"].map { root.appendingPathComponent("CoreRust/target/\($0)/liboneboard_ffi.dylib").path }
        guard let library = paths.first(where: manager.fileExists(atPath:)) else {
            throw XCTSkip("Build CoreRust with cargo build --locked -p oneboard-ffi before this integration suite")
        }
        let bridge = CoreRustBridge(explicitLibraryPath: library)
        XCTAssertEqual(bridge.loadedLibraryPath, library)
        let discovery = MCPClientDiscovery(home: home, environment: [:], applications: [:], running: [])
        let file = try XCTUnwrap(discovery.detect(profile, managed: true)).file
        return Config(profile: profile, disk: MCPConfigDisk(home: home, file: file, profile: profile),
                      directory: home.appendingPathComponent("private"), bridge: bridge, command: path ?? command)
    }

    private func put(_ text: String, _ target: Config) throws {
        try target.disk.checkPath(create: true)
        try Data(text.utf8).write(to: target.disk.file, options: .atomic)
        XCTAssertEqual(chmod(target.disk.file.path, 0o600), 0)
    }

    private func run(_ action: ClientSetupAction, _ config: Config) throws {
        try config.apply(action, expected: config.inspect().fingerprint)
    }

    func testFourProfilesDetectReadOnlyMergeRepeatRemoveAndUndo() throws {
        for profile in MCPProfile.allCases {
            let config = try config(profile)
            let before = try XCTUnwrap(examples[profile])
            XCTAssertEqual(try config.inspect().state, .missing)
            XCTAssertFalse(manager.fileExists(atPath: config.disk.file.deletingLastPathComponent().path))
            try put(before, config)
            XCTAssertFalse(try config.inspect().managed)
            XCTAssertFalse(manager.fileExists(atPath: config.receiptURL.path))
            try run(.configure, config)
            let installed = try config.disk.read()
            let state = try config.inspect()
            XCTAssertEqual(state.state, .current)
            XCTAssertTrue(state.canUndo)
            XCTAssertNotNil(state.marker)
            XCTAssertTrue(try String(contentsOf: config.disk.file, encoding: .utf8).contains("unrelated-private"))
            XCTAssertFalse(try String(contentsOf: config.receiptURL, encoding: .utf8).contains("unrelated-private"))
            try run(.configure, config)
            XCTAssertEqual(try config.disk.read(), installed)
            try run(.remove, config)
            XCTAssertEqual(try config.disk.read().data, Data(before.utf8))
            try run(.restore, config)
            XCTAssertEqual(try config.disk.read(), installed)
            XCTAssertFalse(try config.inspect().canUndo)
            XCTAssertEqual(try config.inspect().marker, state.marker)
        }
    }

    func testFreshDeepSeekProfilePreservesCommentsAndRestoresItsEmptyArray() throws {
        let config = try config(.deepseek)
        let template = "# desktop\r\n# 保留说明\r\n[]\r\n"
        try put(template, config)
        try run(.configure, config)
        let installed = try XCTUnwrap(config.disk.read().data)
        XCTAssertTrue(String(decoding: installed, as: UTF8.self).hasPrefix("# desktop\r\n# 保留说明\r\n- insert:"))
        try run(.remove, config)
        XCTAssertEqual(try config.disk.read().data, Data(template.utf8))
        try run(.restore, config)
        try put(String(decoding: installed, as: UTF8.self) + "# later\r\n", config)
        XCTAssertFalse(try config.inspect().canUndo)
        try run(.remove, config)
        XCTAssertEqual(try config.disk.read().data, Data((template + "# later\r\n").utf8))
    }

    func testAbsentFilePathMigrationRepairAndUndoDeletedEntry() throws {
        for profile in MCPProfile.allCases {
            let old = try config(profile, path: "/tmp/old/OneBoardMCP")
            let current = try config(profile)
            try run(.configure, old)
            try run(.restore, old)
            XCTAssertNil(try old.disk.read().data)
            try run(.configure, old)
            XCTAssertEqual(try current.inspect().state, .stale)
            try run(.configure, current)
            XCTAssertEqual(try current.inspect().state, .current)
            try run(.restore, current)
            XCTAssertEqual(try current.inspect().state, .stale)
            let before = try XCTUnwrap(examples[profile])
            try put(before, current)
            XCTAssertEqual(try current.inspect().state, .missing)
            XCTAssertTrue(try current.inspect().managed)
            try run(.configure, current)
            try run(.restore, current)
            XCTAssertEqual(try current.disk.read().data, Data(before.utf8))
            XCTAssertEqual(try current.inspect().state, .missing)
        }
    }

    func testEditedAndSelfCreatedEntriesCannotBeClaimedOrRemoved() throws {
        for profile in MCPProfile.allCases {
            let item = try config(profile)
            try run(.configure, item)
            let text = try String(contentsOf: item.disk.file, encoding: .utf8)
            try put(text.replacingOccurrences(of: "OneBoardMCP", with: "CustomMCP"), item)
            let modified = try item.disk.read()
            XCTAssertEqual(try item.inspect().state, .conflict)
            for action in [ClientSetupAction.remove, .configure, .restore] {
                XCTAssertThrowsError(try run(action, item))
                XCTAssertEqual(try item.disk.read(), modified)
            }
            try put(text, item)
            try manager.removeItem(at: item.receiptURL)
            XCTAssertEqual(try item.inspect().state, .conflict)
            XCTAssertThrowsError(try run(.remove, item))
            XCTAssertThrowsError(try run(.configure, item))
            XCTAssertEqual(try item.disk.read().data, Data(text.utf8))
        }
    }

    func testConcurrentChangesAndUnrelatedEditsSurvive() throws {
        for profile in MCPProfile.allCases {
            let item = try config(profile)
            let stale = try item.inspect()
            try put(try XCTUnwrap(examples[profile]), item)
            XCTAssertThrowsError(try item.apply(.configure, expected: stale.fingerprint))
            try run(.configure, item)
            let edited = try String(contentsOf: item.disk.file, encoding: .utf8)
                .replacingOccurrences(of: "unrelated-private", with: "later-edit")
            try put(edited, item)
            XCTAssertFalse(try item.inspect().canUndo)
            XCTAssertThrowsError(try run(.restore, item))
            try run(.remove, item)
            let final = try String(contentsOf: item.disk.file, encoding: .utf8)
            XCTAssertTrue(final.contains("later-edit"))
            XCTAssertFalse(final.contains("OneBoardMCP"))
        }
    }

    func testInterruptedTransactionIsReconciledWithoutMutatingOnDetection() throws {
        let item = try config(.codex)
        let original = try XCTUnwrap(examples[.codex])
        try put(original, item)
        try run(.configure, item)
        var receipt = try JSONDecoder().decode(Config.Receipt.self, from: Data(contentsOf: item.receiptURL))
        let undo = try XCTUnwrap(receipt.undo)
        receipt.owner = undo.previous
        receipt.pending = undo
        receipt.undo = nil
        let checkpoint = try JSONEncoder().encode(receipt)
        try MCPPrivateFiles.save(checkpoint, at: item.receiptURL)
        let leftover = try MCPPrivateFiles.stage(Data(original.utf8), in: item.disk.file.deletingLastPathComponent(), id: undo.staging)
        let inspected = try item.inspect()
        XCTAssertTrue(inspected.interrupted && inspected.managed && inspected.canUndo)
        XCTAssertTrue(manager.fileExists(atPath: leftover.path))
        XCTAssertEqual(try Data(contentsOf: item.receiptURL), checkpoint)
        try run(.restore, item)
        XCTAssertFalse(manager.fileExists(atPath: leftover.path))
        XCTAssertEqual(try item.disk.read().data, Data(original.utf8))
        try MCPPrivateFiles.save(checkpoint, at: item.receiptURL)
        try put(original + "# later edit", item)
        XCTAssertThrowsError(try item.inspect())
        XCTAssertEqual(try item.disk.read().data, Data((original + "# later edit").utf8))
    }

    func testValidationFailureRollsBackAndConcurrentWritersWin() throws {
        let disk = MCPConfigDisk(home: home, file: home.appendingPathComponent("test.json"))
        let absent = try disk.read()
        let original = MCPConfigDisk.Image(data: Data("abc".utf8), mode: 0o600)
        let changed = MCPConfigDisk.Image(data: Data("xyz".utf8), mode: 0o600)
        for (before, after) in [(absent, original), (original, absent), (original, changed)] {
            if let bytes = before.data { try MCPPrivateFiles.save(bytes, at: disk.file) }
            let id = UUID()
            XCTAssertThrowsError(try disk.replace(before, with: after, staging: id) { image in
                XCTAssertEqual(image, after)
                throw ClientConfigError.invalid
            })
            XCTAssertEqual(try disk.read(), before)
            XCTAssertFalse(manager.fileExists(atPath: disk.temporary(id).path))
        }
        let stage = UUID()
        XCTAssertThrowsError(try disk.replace(original, with: changed, staging: stage) { _ in
            try MCPPrivateFiles.save(Data("later".utf8), at: disk.file)
            throw ClientConfigError.invalid
        })
        XCTAssertEqual(try disk.read().data, Data("later".utf8))
        XCTAssertEqual(try disk.read(disk.temporary(stage)), original)
    }

    func testSymlinksHardLinksWorldWriteAndOversizeAreRejected() throws {
        let file = home.appendingPathComponent("config.json")
        let disk = MCPConfigDisk(home: home, file: file)
        let target = home.appendingPathComponent("other")
        try MCPPrivateFiles.save(Data("fixture".utf8), at: target)
        try manager.createSymbolicLink(at: file, withDestinationURL: target)
        XCTAssertThrowsError(try disk.read())
        try manager.removeItem(at: file)
        try manager.linkItem(at: target, to: file)
        XCTAssertThrowsError(try disk.read())
        try manager.removeItem(at: file)
        try MCPPrivateFiles.save(Data(count: 221 * 1024), at: file)
        XCTAssertThrowsError(try disk.read())
        try MCPPrivateFiles.save(Data(), at: file)
        XCTAssertEqual(chmod(file.path, 0o666), 0)
        XCTAssertThrowsError(try disk.read())
        let alias = home.appendingPathComponent("alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: home)
        let joined = MCPConfigDisk(home: home, file: alias.appendingPathComponent("other"))
        XCTAssertThrowsError(try joined.checkPath(create: true))
        XCTAssertThrowsError(try joined.read())
        XCTAssertEqual(try Data(contentsOf: target), Data("fixture".utf8))
    }

    func testRelocatedProfileIsPinnedAndNeverFollowsRetargetedLinks() throws {
        for profile in MCPProfile.allCases {
            let route = MCPClientDiscovery.location(profile)
            let link = home.appendingPathComponent(route.root)
            let physical = home.appendingPathComponent("profiles/\(profile.rawValue)", isDirectory: true)
            try manager.createDirectory(at: physical, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.createSymbolicLink(at: link, withDestinationURL: physical)
            let item = try config(profile)
            XCTAssertEqual(item.disk.file.path, physical.appendingPathComponent(route.file).path)
            let original = try XCTUnwrap(examples[profile])
            try put(original, item)
            try run(.configure, item)
            try run(.remove, item)
            XCTAssertEqual(try item.disk.read().data, Data(original.utf8))
            let snapshot = try item.inspect()
            try manager.removeItem(at: link)
            let other = home.appendingPathComponent("alternate")
            try manager.createDirectory(at: other, withIntermediateDirectories: true)
            try manager.createSymbolicLink(at: link, withDestinationURL: other)
            XCTAssertThrowsError(try item.apply(.configure, expected: snapshot.fingerprint))
            XCTAssertThrowsError(try config(profile).inspect())
            XCTAssertTrue(try manager.contentsOfDirectory(atPath: other.path).isEmpty)
            try manager.removeItem(at: link)
            try manager.createSymbolicLink(at: link, withDestinationURL: home.deletingLastPathComponent())
            XCTAssertThrowsError(try config(profile).inspect())
        }
    }
}

extension MCPClientConfigurationTests {
    func testAccessMigrationAndRevocation() throws {
        let subject = UUID(), peer = UUID()
        let old = Data(#"{"domain":"\#(UUID())","enabled":true,"activity":[]}"#.utf8)
        var state = try JSONDecoder().decode(ToolAccessState.self, from: old)
        XCTAssertTrue(state.permits(subject, verified: true))
        state.remember(subject, allowed: true)
        XCTAssertEqual(state.creators, [subject])
        state.revoke(subject, verified: true)
        state.revoke(UUID(), verified: false)
        let saved = try JSONDecoder().decode(ToolAccessState.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(saved.permits(subject, verified: true))
        XCTAssertTrue(saved.permits(peer, verified: true))
        XCTAssertFalse(saved.permits(UUID(), verified: false))
        XCTAssertEqual(saved.creators, [])
    }
}
