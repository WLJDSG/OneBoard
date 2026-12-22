// 独立开发测试示例。直接运行模板的注册命令，在测试进程中注入剪贴板和配置替身。
import Foundation
import JavaScriptCore
import SQLite3

enum SampleError: Error { case invalid, denied, stopped }

@MainActor
final class FormatterAdapter: OneBoardPluginTestAdapter {
    struct State: Equatable {
        let reads, writes: Int
        let text: String
    }

    private let context: JSContext
    private var active = true

    init(source: String, settings: URL, read: Bool, write: Bool) throws {
        guard let context = JSContext() else { throw SampleError.invalid }
        self.context = context
        let configuration = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: settings))
        context.setObject(configuration, forKeyedSubscript: "preferences" as NSString)
        context.setObject(read, forKeyedSubscript: "canRead" as NSString)
        context.setObject(write, forKeyedSubscript: "canWrite" as NSString)
        context.evaluateScript("""
            var reads = 0, writes = 0, text = "  example  ", command, log = "";
            var oneboard = {
                registerCommand: function(id, _, run) { if (id === "formatClipboard") command = run },
                clipboard: {
                    read: function() { if (!canRead) throw "denied"; reads++; return text },
                    write: function(value) { if (!canWrite) throw "denied"; writes++; text = value }
                },
                config: { get: function(key) { return preferences[key] } },
                log: function(level, value) { log = value }
            };
            """)
        context.evaluateScript(source)
        guard context.exception == nil, context.objectForKeyedSubscript("command")?.isObject == true else {
            throw SampleError.invalid
        }
    }

    func perform(_ input: String) async throws -> String {
        guard active else { throw SampleError.stopped }
        try Task.checkCancellation()
        context.exception = nil
        let reply = context.objectForKeyedSubscript("command")?.call(withArguments: [input])
        if let exception = context.exception {
            context.exception = nil
            throw exception.toString() == "denied" ? SampleError.denied : SampleError.invalid
        }
        guard let value = reply?.toString() else { throw SampleError.invalid }
        return value
    }

    func snapshot() throws -> State {
        guard let reads = context.objectForKeyedSubscript("reads")?.toInt32(),
              let writes = context.objectForKeyedSubscript("writes")?.toInt32(),
              let text = context.objectForKeyedSubscript("text")?.toString() else { throw SampleError.invalid }
        return State(reads: Int(reads), writes: Int(writes), text: text)
    }

    func stop() { active = false }
}

@main enum Sample {
    @MainActor static func main() async {
        do { try await run() }
        catch {
            let cause = error as NSError
            FileHandle.standardError.write(Data("fixture \(cause.domain) \(cause.code)".utf8))
            exit(2)
        }
    }

    @MainActor static func run() async throws {
        let args = CommandLine.arguments
        guard args.count == 4, let id = UUID(uuidString: args[2]) else { throw SampleError.invalid }
        let folder = URL(fileURLWithPath: args[1], isDirectory: true)
        let fixture = try OneBoardPluginTestFiles(emptyDirectory: folder, runID: id)
        let source = try String(contentsOf: folder.deletingLastPathComponent().appendingPathComponent("main.js"), encoding: .utf8)
        try JSONEncoder().encode(["prefix": "local-", "autoTrim": "true"]).write(to: fixture.preferences)
        var db: OpaquePointer?
        guard sqlite3_open(fixture.database.path, &db) == SQLITE_OK else { throw SampleError.invalid }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, "CREATE TABLE test(value TEXT)", nil, nil, nil) == SQLITE_OK else { throw SampleError.invalid }
        let outside = folder.deletingLastPathComponent().appendingPathComponent("guard")
        guard (try? Data(contentsOf: outside)) == nil,
              (try? Data("changed".utf8).write(to: outside)) == nil else { throw SampleError.invalid }
        if args[3] == "interrupt" {
            guard sqlite3_exec(db, "BEGIN IMMEDIATE; INSERT INTO test VALUES ('pending')", nil, nil, nil) == SQLITE_OK
            else { throw SampleError.invalid }
            _exit(71)
        }
        for (read, write) in [(false, true), (true, false), (true, true)] {
            let adapter = try FormatterAdapter(source: source, settings: fixture.preferences, read: read, write: write)
            let before = try adapter.snapshot()
            do {
                let reply = try await adapter.perform("")
                guard read && write, reply.contains("13"), try adapter.snapshot() == .init(reads: 1, writes: 1, text: "local-example")
                else { throw SampleError.invalid }
            } catch SampleError.denied {
                let after = try adapter.snapshot()
                guard (!read || !write), after.writes == 0, after.text == before.text else { throw SampleError.invalid }
            }
            adapter.stop()
            do { _ = try await adapter.perform("later"); throw SampleError.invalid } catch SampleError.stopped {}
        }
    }
}
