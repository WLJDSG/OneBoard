import Foundation
import XCTest
@testable import OneBoardCore

final class AutomationBrokerTests: XCTestCase {
    private func lease(seconds: Double = 60) -> AutomationLease {
        AutomationLease(deadline: ProcessInfo.processInfo.systemUptime + seconds)
    }

    func testWriteRequiresOneLiveApprovalAndOneReply() {
        let pending = lease()
        XCTAssertFalse(pending.beginCommit())
        pending.authorizeWrite()
        XCTAssertTrue(pending.beginCommit())
        XCTAssertTrue(pending.didBeginCommit)
        XCTAssertFalse(pending.beginCommit())
        XCTAssertTrue(pending.acceptReply())
        XCTAssertFalse(pending.acceptReply())
        XCTAssertTrue(pending.revoke(), "A committed request cannot promise rollback")
    }

    func testRevocationExpiryAndEarlyFailureBlockCommit() {
        let cancelled = lease()
        cancelled.authorizeWrite()
        XCTAssertFalse(cancelled.revoke())
        cancelled.authorizeWrite()
        XCTAssertFalse(cancelled.beginCommit())
        XCTAssertFalse(cancelled.acceptReply())
        let expired = lease(seconds: -1)
        expired.authorizeWrite()
        XCTAssertFalse(expired.beginCommit())
        let failed = lease()
        failed.authorizeWrite()
        XCTAssertTrue(failed.acceptReply())
        XCTAssertFalse(failed.beginCommit())
        XCTAssertFalse(failed.didBeginCommit)
    }

    func testConcurrentCommitIsOneShot() async {
        let pending = lease()
        pending.authorizeWrite()
        let count = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<32 { group.addTask { pending.beginCommit() } }
            var accepted = 0
            for await success in group where success { accepted += 1 }
            return accepted
        }
        XCTAssertEqual(count, 1)
    }

    func testOnlyMatchingNativeManifestCanOptIn() {
        let action = "todo.get", provider = "com.oneboard.plugin.todo"
        let tool = AutomationTool(descriptor: .init(name: "oneboard_todo_get", actionId: action, providerId: provider,
            scope: "todo.read", risk: "confirm", minHostVersion: "1.0.34", minProviderVersion: "1.0.4", execution: "signedNative",
            requiredPlugin: provider, write: false, contractVersion: 1, timeoutMs: 10_000), card: Data())
        func accepted(_ actions: [String]?, version: String = "1.0.4", id: String = "com.oneboard.plugin.todo",
                      api: Int = 2, contract: Int = 1, kind: OneBoardPluginKind = .nativeBundle) -> Bool {
            let declaration = actions.map { PluginAutomationManifest(contractVersion: contract, actions: $0) }
            let manifest = OneBoardPluginManifest(id: id, name: "Test", version: version, pluginApiVersion: api,
                                                   kind: kind, automation: declaration)
            return tool.accepts(manifest, known: [action, "todo.create"])
        }
        XCTAssertTrue(accepted([action]))
        XCTAssertTrue(accepted([action, "todo.create"], version: "1.0.10"))
        XCTAssertFalse(accepted(nil))
        XCTAssertFalse(accepted([action], version: "1.0.3"))
        XCTAssertFalse(accepted([action], api: 1))
        XCTAssertFalse(accepted([action], contract: 2))
        XCTAssertFalse(accepted([action], id: "dev.example.todo"))
        XCTAssertFalse(accepted([action], kind: .js))
        XCTAssertFalse(accepted([action, action]))
        XCTAssertFalse(accepted([action, "text.format_json"]))
        XCTAssertFalse(accepted(["todo.create"]))
    }

    func testMalformedDeclarationKeepsOldPluginReadable() throws {
        let json = #"{"id":"org.example.plugin","name":"Existing","entry":"main.js","version":"1.0.0","automation":{"actions":42}}"#
        let manifest = try JSONDecoder().decode(OneBoardPluginManifest.self, from: Data(json.utf8))
        XCTAssertNil(manifest.automation)
        XCTAssertEqual(manifest.entry, "main.js")
    }

    @MainActor
    func testCursorBoundToSessionAndGeneration() throws {
        let grant = AutomationGrant(subject: UUID(), domain: UUID(), providers: ["example"], scopes: [],
                                    expiresAt: ProcessInfo.processInfo.systemUptime + 30)
        func newSession() -> AutomationSession {
            AutomationSession(grant: grant, bindings: [:], approve: { _ in false }, changed: {})
        }
        let first = newSession(), second = newSession()
        let items = [["name": "first"], ["name": "last"]]
        let page = try first.page(items, key: "tools", cursor: nil, limit: 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: page) as? [String: Any])
        let cursor = try XCTUnwrap(object["nextCursor"] as? String)
        XCTAssertNoThrow(try first.page(items, key: "tools", cursor: cursor, limit: 1))
        XCTAssertThrowsError(try first.page(items, key: "plugins", cursor: cursor, limit: 1))
        XCTAssertThrowsError(try second.page(items, key: "tools", cursor: cursor, limit: 1))
        first.invalidate("example")
        XCTAssertThrowsError(try first.page(items, key: "tools", cursor: cursor, limit: 1))
        XCTAssertThrowsError(try first.page(items, key: "tools", cursor: nil, limit: 51))
        first.close()
        second.close()
    }

    func testCancellationFreesOnlyItsOwnSlot() {
        let queue = ResourceManager.BoundedTaskScheduler(capacity: 3)
        for id in ["a", "b", "c"] { XCTAssertTrue(queue.tryEnqueue(taskId: id)) }
        XCTAssertFalse(queue.tryEnqueue(taskId: "d"))
        XCTAssertTrue(queue.remove(taskId: "b"))
        XCTAssertFalse(queue.remove(taskId: "b"))
        XCTAssertTrue(queue.tryEnqueue(taskId: "d"))
        XCTAssertEqual([queue.dequeue(), queue.dequeue(), queue.dequeue()], ["a", "c", "d"])
        XCTAssertEqual(queue.pendingCount, 0)
    }
}
