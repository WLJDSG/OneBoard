import AppKit
import CryptoKit
import Foundation

// Values mirrored from ScreenshotPluginSupport. The two plugins normally have distinct Constants types.
extension Constants.UserDefaultsKeys {
    static let ocrServiceType = "ocrServiceType"
    static let ocrAIProviderID = "ocrAIProviderID"
    static let translationServiceType = "translationServiceType"
}

private final class Translator: FixtureHost {
    private let lock = NSLock()
    private var count = 0
    private var leaked = false
    var calls: Int { lock.withLock { count } }
    var clean: Bool { lock.withLock { !leaked } }
    override func log(level: String, message: String) {
        if message.contains("4826") || message.contains(NSHomeDirectory()) { lock.withLock { leaked = true } }
    }
    @objc func completeAI(selection: String, prompt: String, bypassProxy: Bool,
                          completion: @escaping @Sendable (String?, String?) -> Void) {
        lock.withLock { count += 1 }
        guard selection == "dev.fixture.translator", !bypassProxy,
              prompt.contains("from en into zh-Hans"), prompt.hasSuffix("ONEBOARD 4826") else {
            completion(nil, "UNEXPECTED_TRANSLATION")
            return
        }
        completion("  译文夹具4826\n", nil)
    }
}

@MainActor enum Scenarios {
    static let handlers: [String: Scenario] = ["workflow": exercise]

    private static func handles(_ c: Checks) async throws {
        typealias Pool = OneBoardPluginTestHandles<Int>
        let subject = UUID(), connection = UUID()
        var time: TimeInterval = 0
        let pool = Pool(subject: subject, connection: connection, clock: { time })
        func read(_ token: UUID) async throws -> Int {
            try await pool.withValue(token, subject: subject, connection: connection) { $0 }
        }
        let first = try pool.insert(0)
        for (owner, session) in [(UUID(), connection), (subject, UUID())] {
            let value = try? await pool.withValue(first, subject: owner, connection: session) { $0 }
            try c.require(value == nil, "cross_client")
        }
        time = 299
        let live = try await read(first)
        time = 599
        let expired = try? await read(first)
        try c.require(live == 0 && expired == nil, "handle_expiry")
        var keys = [UUID]()
        for i in 0..<16 { time += 1; keys.append(try pool.insert(i)) }
        func hold(_ depth: Int) async throws {
            if depth == keys.count {
                do {
                    _ = try pool.insert(-1)
                    throw Failure("NOT_BUSY")
                } catch Pool.AccessError.busy { try c.require(depth == 16, "handle_busy") }
                return
            }
            try await pool.withValue(keys[depth], subject: subject, connection: connection) { value in
                try c.require(value == depth, "exclusive")
                try await hold(depth + 1)
                time += 1
            }
        }
        try await hold(0)
        let next = try pool.insert(16)
        let oldest = try? await read(keys[15])
        let recentlyUsed = try await read(keys[0])
        let newest = try await read(next)
        try c.require(oldest == nil && recentlyUsed == 0 && newest == 16, "handle_capacity")
        let stopped = try? await pool.withValue(next, subject: subject, connection: connection) { value in
            pool.stop()
            return value
        }
        let after = try? await read(keys[0])
        try c.require(stopped == nil && after == nil && (try? pool.insert(17)) == nil, "disconnect")
    }

    private static func frame() -> NSImage {
        let size = NSSize(width: 760, height: 134)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        ("ONEBOARD 4826" as NSString).draw(at: NSPoint(x: 32, y: 25), withAttributes: [
            .font: NSFont.systemFont(ofSize: 70, weight: .bold), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
        return NSImage(cgImage: rep.cgImage!, size: size)
    }

    private enum Stage: String, CaseIterable { case image, recognize, translate, create }
    private enum Denial: Error { case revoked }
    private static func exercise(_ c: Checks) async throws {
        try await handles(c)
        let subject = UUID(), connection = UUID(), domain = UUID()
        let repo = TodoRepository(databaseURL: c.home.appendingPathComponent("chain.sqlite"))
        let translate = ConfiguredAITranslationService(selection: "dev.fixture.translator")
        let missing = try? await translate.translate("test", from: "en", to: "zh-Hans")
        try c.require(missing == nil, "missing_ai")
        let host = Translator()
        PluginHostBridge.context = host
        defer { PluginHostBridge.context = nil }
        let idempotency = UUID().uuidString
        var authorized = Set(Stage.allCases)
        var calls = [Stage]()
        var refused = [Stage]()
        var grantCommit = true
        func check(_ stage: Stage) throws {
            guard authorized.contains(stage) else {
                refused.append(stage)
                throw Denial.revoked
            }
            calls.append(stage)
        }
        func invoke() async throws -> (String, Bool) {
            let pool = OneBoardPluginTestHandles<NSImage>(subject: subject, connection: connection)
            defer { pool.stop() }
            try check(.image)
            let token = try pool.insert(frame())
            try check(.recognize)
            let raw = try await pool.withValue(token, subject: subject, connection: connection) { image in
                try await AppleVisionOCRService().recognizeText(in: image, language: "en-US")
            }
            let normalized = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ").uppercased()
            try c.require(normalized == "ONEBOARD 4826", "ocr_result")
            try check(.translate)
            let translated = try await translate.translate(normalized, from: "en", to: "zh-Hans")
            try c.require(translated == "译文夹具4826", "translator")
            try check(.create)
            let args = ["text": translated, "idempotencyKey": idempotency]
            let bytes = try JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            let request: [String: Any] = ["actionID": "todo.create", "contractVersion": 1,
                "subject": subject.uuidString, "domain": domain.uuidString, "digest": digest, "arguments": args]
            let allow = grantCommit
            let result = try await TodoAutomation.perform(String(decoding: JSONSerialization.data(withJSONObject: request), as: UTF8.self),
                                                           repository: repo, beginCommit: { allow })
            let response = try JSONSerialization.jsonObject(with: Data(result.response.utf8)) as? [String: Any]
            guard let item = response?["result"] as? [String: Any], let id = item["id"] as? String,
                  UUID(uuidString: id) != nil, item["revision"] as? Int == 1, item["text"] == nil
            else { throw Failure("INVALID_RECEIPT") }
            return (id, result.changed)
        }
        for (index, denied) in Stage.allCases.enumerated() {
            calls.removeAll()
            refused.removeAll()
            authorized.remove(denied)
            let previous = host.calls
            do {
                _ = try await invoke()
                throw Failure("NOT_DENIED")
            } catch Denial.revoked {
                try c.require(refused == [denied] && calls == Array(Stage.allCases.prefix(index)) &&
                              host.calls == previous + (index > 2 ? 1 : 0), "step_denied")
            }
            let rows = try await repo.totalCount()
            try c.require(rows == 0, "stop_no_write")
            authorized.insert(denied)
        }
        grantCommit = false
        do {
            _ = try await invoke()
            throw Failure("LATE_COMMIT")
        } catch is CancellationError {
            let rows = try await repo.totalCount()
            try c.require(rows == 0, "commit_revoked")
        }
        grantCommit = true
        let first = try await invoke()
        let retry = try await invoke()
        let rows = try await repo.fetchActive(limit: nil)
        try c.require(rows.count == 1 && rows[0].text == "译文夹具4826" &&
                      rows[0].reminderIdentifier == nil && rows[0].sourceAppBundleId == nil, "todo_result")
        try c.require(first.1 && !retry.1 && first.0 == retry.0, "workflow_once")
        try c.require(host.clean && host.calls == 4, "no_plaintext")
    }
}

