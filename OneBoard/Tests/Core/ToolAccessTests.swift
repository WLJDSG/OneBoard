import Foundation
import XCTest
import OneBoardMCPTransport
@testable import OneBoardCore

final class ToolAccessTests: XCTestCase {
    private let all = Set(AccessTool.allCases)

    func testReconnectRestoresOnlyLocalCreationForSameVerifiedSubject() throws {
        let subject = UUID(), peer = UUID()
        var state = ToolAccessState()
        state.remember(subject, allowed: true)
        state = try JSONDecoder().decode(ToolAccessState.self, from: JSONEncoder().encode(state))
        func restored(_ id: UUID, verified: Bool = true, local: Bool = true) -> AccessGrant {
            state.initialGrant(for: id, verified: verified, eligible: all, local: local)
        }
        XCTAssertEqual(restored(subject).tools, all)
        XCTAssertTrue(restored(subject).rememberCreation)
        XCTAssertEqual(restored(peer).tools, all)
        XCTAssertFalse(restored(peer).rememberCreation)
        XCTAssertEqual(restored(subject, local: false).tools, all)
        XCTAssertFalse(restored(subject, local: false).rememberCreation)
        XCTAssertEqual(restored(subject, verified: false).tools, all)
        XCTAssertFalse(restored(subject, verified: false).rememberCreation)
        XCTAssertTrue(state.initialGrant(for: subject, verified: true, eligible: [], local: true).tools.isEmpty)
        state.revoke(subject, verified: true)
        XCTAssertTrue(restored(subject).tools.isEmpty)
        state.blocked = nil
        XCTAssertEqual(restored(subject).tools, all)
        XCTAssertFalse(restored(subject).rememberCreation)
        state.revoke(peer, verified: false)
        XCTAssertTrue(restored(UUID(), verified: false).tools.isEmpty)
    }

    func testGrantUsesSignatureActionAndExactSelectedRevision() {
        var grant = AccessGrant()
        XCTAssertFalse(grant.allowed(verified: true, eligible: all, items: []))
        grant.tools = [.format]
        XCTAssertTrue(grant.allowed(verified: false, eligible: all, items: []))
        grant.minutes = true
        XCTAssertTrue(grant.allowed(verified: false, eligible: all, items: []))
        grant.minutes = false
        grant.tools.insert(.plugins)
        XCTAssertTrue(grant.allowed(verified: false, eligible: all, items: []))
        XCTAssertFalse(grant.allowed(verified: true, eligible: [.format], items: []))
        grant.tools = [.read, .complete]
        let item = AccessItem(id: "fixture", title: "test", completed: false, revision: 2)
        // Pinning a specific item is optional; unpinned grants check ownership per call.
        XCTAssertTrue(grant.allowed(verified: true, eligible: all, items: [item]))
        grant.item = item
        XCTAssertTrue(grant.allowed(verified: true, eligible: all, items: [item]))
        let changed = AccessItem(id: item.id, title: item.title, completed: true, revision: 3)
        XCTAssertFalse(grant.allowed(verified: true, eligible: all, items: [changed]))
        XCTAssertTrue(grant.allowed(verified: false, eligible: all, items: [item]))
    }

    func testLocalGreetingAndRateBudgetHaveHardLimits() throws {
        XCTAssertEqual(Set(MCPProfile.allCases.map(\.rawValue)), ["codex", "workbuddy", "antigravity", "deepseek"])
        let id = UUID()
        let frame = BridgeGreeting(profile: .codex, entry: id).bytes
        let hello = try XCTUnwrap(BridgeGreeting(bytes: frame))
        XCTAssertEqual(hello.entry, id)
        XCTAssertEqual(hello.code.utf8.count, 6)
        XCTAssertNil(BridgeGreeting(bytes: frame.dropLast()))
        XCTAssertNil(BridgeGreeting(bytes: frame.dropLast() + [0]))
        var budget = MCPFrameBudget()
        for _ in 0..<32 { XCTAssertTrue(budget.accept(at: 10)) }
        XCTAssertFalse(budget.accept(at: 10.999))
        XCTAssertTrue(budget.accept(at: 11))
    }

    func testWireResultChecksEscapingAndFinalFrame() throws {
        let small = Data(#"{"text":"OK"}"#.utf8)
        for structured in [false, true] {
            let data = try XCTUnwrap(MCPChannel.successFrame(.text("7"), small, structured: structured))
            let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(decoded["id"] as? String, "7")
            let result = try XCTUnwrap(decoded["result"] as? [String: Any])
            XCTAssertEqual(result["structuredContent"] != nil, structured)
        }
        let large = try JSONEncoder().encode(["text": String(repeating: "a", count: 140_000)])
        XCTAssertNil(MCPChannel.successFrame(.number(7), large, structured: true))
        XCTAssertNotNil(MCPChannel.successFrame(.number(7), large, structured: false))
        XCTAssertNotEqual(MCPIdentifier.text("7"), .number(7))
    }

    func testDefaultOffAuditIsBoundedAndCannotPersistInput() throws {
        var state = ToolAccessState()
        XCTAssertFalse(state.enabled)
        XCTAssertNotEqual(state.domain, ToolAccessState().domain)
        let now = Date()
        func entry(_ age: Double, _ outcome: String = "OK") -> AccessActivity {
            AccessActivity(id: UUID(), time: now.addingTimeInterval(-age), subject: UUID(), action: .format,
                           decision: .allow, outcome: outcome, elapsedMS: 1)
        }
        state.activity = (1...1004).reversed().map { entry(Double($0)) }
        state.activity += [entry(ToolAccessState.retention), entry(-2), entry(0, "private-input")]
        state.prune(now: now)
        XCTAssertEqual(state.activity.count, 1000)
        XCTAssertEqual(state.activity.first?.time, now.addingTimeInterval(-1000))
        let data = try JSONEncoder().encode(state)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private-input"))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), ["domain", "enabled", "activity"])
        let row = try XCTUnwrap((fields["activity"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(row.keys), ["id", "time", "subject", "action", "decision", "outcome", "elapsedMS"])
    }

    func testAuditIsReadOnlyUntilOptInAndOnlyPersistsLastState() async throws {
        let root = try mcpTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = ToolAccessStorage(directory: root)
        var state = try await storage.load()
        XCTAssertFalse(state.enabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        for value in [true, false, true, false] {
            state.enabled = value
            storage.save(state) { XCTFail("isolated audit write failed") }
        }
        await storage.flush()
        let saved = try await storage.load()
        XCTAssertEqual(saved.domain, state.domain)
        XCTAssertFalse(saved.enabled)
        let file = root.appendingPathComponent("access-v1.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(chmod(file.path, 0o644), 0)
        do { _ = try await storage.load(); XCTFail("unsafe file accepted") } catch {}
    }

    func testDisconnectedLeaseCannotBeginCommit() {
        let lease = AutomationLease(deadline: ProcessInfo.processInfo.systemUptime + 60, connected: { false })
        lease.authorizeWrite()
        XCTAssertFalse(lease.beginCommit())
    }

    func testHostWriteApprovalDoesNotRequireRemindersForNonTodoTools() {
        let now = Date().addingTimeInterval(60)
        let approval = AutomationApproval(connection: UUID(), request: UUID(), subject: UUID(),
                                          domain: UUID(), runtime: UUID(), action: "host.set_appearance",
                                          digest: "abc")
        let pending = ToolAccessController.PendingApproval(approval: approval, reminders: nil, expires: now)
        XCTAssertNil(pending.reminders)
        XCTAssertEqual(pending.approval.action, "host.set_appearance")
    }

    @MainActor
    func testPreviewFieldsFormatsChinesePathsBooleansAndTruncatesArraysSafely() throws {
        let descriptor = AutomationTool.Descriptor(
            name: "oneboard_staging_add",
            actionId: "staging.add",
            providerId: "host",
            scope: "staging.write",
            risk: "safe",
            minHostVersion: "1.0.34",
            minProviderVersion: "1.0.34",
            execution: "host",
            requiredPlugin: nil,
            write: false,
            contractVersion: 1,
            timeoutMs: 10_000
        )
        let tool = AutomationTool(descriptor: descriptor, card: Data("{}".utf8))
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let chinesePaths = (1...6).map { "\(home)/办公/文档/方案-\($0).md" }
        let payload: [String: Any] = [
            "paths": chinesePaths,
            "allowLocation": true,
            "limit": 12,
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
        let fields = ToolAccessController.previewFields(for: tool, arguments: data)
        let summary = ToolAccessController.previewSummary(for: tool, arguments: data)

        XCTAssertFalse(summary.contains("\\U"), "Summary must preserve UTF-8 instead of Foundation ASCII escapes")
        XCTAssertTrue(summary.contains("办公/文档/方案-1.md"))
        XCTAssertTrue(summary.contains("~/办公/文档/方案-1.md"))
        XCTAssertTrue(summary.contains("是"))
        XCTAssertTrue(summary.contains("12"))
        XCTAssertTrue(summary.contains("6"))

        let pathFields = fields.filter(\.isPath)
        XCTAssertEqual(pathFields.count, 5)
        XCTAssertEqual(pathFields.first?.value, "~/办公/文档/方案-1.md")
        XCTAssertTrue(fields.contains { $0.id == "paths.more" })
    }
}
