// Test executable only. The parent creates the private directory and owns the control pipe.
// No app, plugin loader, TCC, network service or production defaults are linked here.
import Darwin
import Foundation
import GRDB

@_silgen_name("ob_fixture_call")
private func fixtureCall(_ data: UnsafeRawPointer, _ count: Int) -> UnsafeMutablePointer<CChar>?
@_silgen_name("ob_fixture_free")
private func fixtureFree(_ pointer: UnsafeMutablePointer<CChar>)

private func core(_ object: Object) throws -> Object {
  let data = try JSONSerialization.data(withJSONObject: object)
  guard let ptr = data.withUnsafeBytes({ fixtureCall($0.baseAddress!, data.count) }) else {
    throw Failure("INVALID_INPUT")
  }
  defer { fixtureFree(ptr) }
  let bytes = Data(bytes: ptr, count: strlen(ptr))
  guard let answer = try JSONSerialization.jsonObject(with: bytes) as? Object else {
    throw Failure("DENIED")
  }
  if let code = answer["error"] as? String {
    throw Failure(code, answer.filter { ["line", "column"].contains($0.key) })
  }
  return answer
}

private final class FixtureStore {
  let queue: DatabaseQueue
  let owner: String
  init(directory: URL, owner: String) throws {
    let db = directory.appendingPathComponent("fixture.sqlite")
    guard directory.lastPathComponent.hasPrefix("mcp-"),
      directory.deletingLastPathComponent().lastPathComponent == ".build-work",
      directory.path == getenv("CFFIXED_USER_HOME").map({ String(cString: $0) }),
      directory.path == getenv("HOME").map({ String(cString: $0) })
    else { throw Failure("DENIED") }
    for suffix in ["", "-wal", "-shm", "-journal"] {
      var info = stat()
      if lstat(db.path + suffix, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
          info.st_uid == getuid()
        else { throw Failure("DENIED") }
      } else if errno != ENOENT {
        throw Failure("DENIED")
      }
    }
    self.owner = owner
    queue = try DatabaseQueue(path: db.path)
    try queue.write { db in
      try db.execute(
        sql: """
          CREATE TABLE IF NOT EXISTS item(
              owner TEXT NOT NULL, id TEXT NOT NULL, body TEXT NOT NULL,
              done INTEGER NOT NULL, revision INTEGER NOT NULL, PRIMARY KEY(owner,id));
          CREATE TABLE IF NOT EXISTS receipt(
              owner TEXT NOT NULL, action TEXT NOT NULL, token TEXT NOT NULL,
              digest TEXT NOT NULL, result BLOB NOT NULL, stamp REAL NOT NULL,
              PRIMARY KEY(owner,action,token));
          """)
    }
  }

  func todo(action: String, args: Object, digest: String, recheck: () throws -> Void) throws
    -> Object
  {
    let now = Date().timeIntervalSince1970
    let owner = self.owner
    let id = args["id"] as? String ?? UUID().uuidString
    func load(_ db: Database) throws -> Row {
      guard
        let row = try Row.fetchOne(
          db, sql: "SELECT * FROM item WHERE owner=? AND id=?",
          arguments: [owner, id])
      else { throw Failure("DENIED") }
      return row
    }
    if action == "todo.get" {
      return try queue.read { db in
        let row = try load(db)
        return [
          "id": id, "text": row["body"] as String, "completed": row["done"] as Bool,
          "revision": row["revision"] as Int,
        ]
      }
    }
    guard let key = args["idempotencyKey"] as? String else { throw Failure("INVALID_INPUT") }
    return try queue.write { db in
      try recheck()
      try db.execute(
        sql: "DELETE FROM receipt WHERE owner=? AND stamp<=?", arguments: [owner, now - 86400])
      if let prior = try Row.fetchOne(
        db, sql: "SELECT * FROM receipt WHERE owner=? AND action=? AND token=?",
        arguments: [owner, action, key])
      {
        guard prior["digest"] as String == digest else { throw Failure("CONFLICT") }
        return try JSONSerialization.jsonObject(with: prior["result"] as Data) as! Object
      }
      let count = try Int.fetchOne(
        db, sql: "SELECT count(*) FROM receipt WHERE owner=?", arguments: [owner])
      guard (count ?? 1000) < 1000 else { throw Failure("BUSY") }
      switch action {
      case "todo.create":
        guard let text = args["text"] as? String else { throw Failure("INVALID_INPUT") }
        try db.execute(sql: "INSERT INTO item VALUES (?,?,?,0,1)", arguments: [owner, id, text])
      case "todo.set_completed":
        let old = try load(db)
        guard let done = args["completed"] as? Bool,
          let revision = args["expectedRevision"] as? Int, revision == old["revision"] as Int
        else { throw Failure("CONFLICT") }
        if old["done"] as Bool != done {
          try db.execute(
            sql: "UPDATE item SET done=?,revision=revision+1 WHERE owner=? AND id=?",
            arguments: [done, owner, id])
        }
      default: throw Failure("DENIED")
      }
      let row = try load(db)
      let result: Object = [
        "id": id, "completed": row["done"] as Bool, "revision": row["revision"] as Int,
      ]
      let receipt = try JSONSerialization.data(withJSONObject: result)
      try db.execute(
        sql: "INSERT INTO receipt VALUES (?,?,?,?,?,?)",
        arguments: [owner, action, key, digest, receipt, now])
      try recheck()
      return result
    }
  }
}

private struct Job {
  let id: Any
  let descriptor: Object
  let arguments: Object
  let generation: UUID
  let deadline: TimeInterval
}

private final class Host: MCPTestWire {
  let control: Int32
  let store: FixtureStore
  let tools: [Object]
  private var allowed = true
  private var todoEnabled = true
  private var paused = false
  private var generation = UUID()
  private let scheduler = ResourceManager.BoundedTaskScheduler(capacity: 8)
  private var jobs = [String: Job]()
  private var offset: TimeInterval = 0
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime + offset }
  private var visible: [Object] {
    guard allowed else { return [] }
    return tools.filter { todoEnabled || $0["providerId"] as? String != "com.oneboard.plugin.todo" }
  }

  init() throws {
    var status = stat()
    guard CommandLine.arguments.count == 2, let fd = Int32(CommandLine.arguments[1]), fd > 2,
      fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFIFO
    else { throw Failure("DENIED") }
    var identity: UInt8 = 0
    guard Darwin.read(fd, &identity, 1) == 1, [65, 66].contains(identity) else {
      throw Failure("DENIED")
    }
    control = fd
    let dir = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
      .deletingLastPathComponent()
    store = try FixtureStore(directory: dir, owner: String(identity))
    let catalog = try core(["op": "catalog"])
    tools = (catalog["tools"] as! [Object]).sorted {
      ($0["name"] as! String) < ($1["name"] as! String)
    }
    super.init(limit: catalog["frameLimit"] as! Int)
  }

  // The stdio client cannot assign grants, simulate time or pause the worker.
  private func controlEvent() throws {
    var byte: UInt8 = 0
    guard Darwin.read(control, &byte, 1) == 1 else { throw Failure("DENIED") }
    switch byte {
    case 80: paused = true  // pause
    case 71: paused = false  // go
    case 84: offset += 11
    case 65, 68, 82, 85:  // allow, disable todo, revoke all, upgrade
      if byte == 65 {
        allowed = true
        todoEnabled = true
      }
      if byte == 68 { todoEnabled = false }
      if byte == 82 { allowed = false }
      generation = UUID()
      if ready { try emit(["method": "notifications/tools/list_changed"]) }
      while let key = scheduler.dequeue() {
        if let job = jobs.removeValue(forKey: key) {
          try finish(job.id, Failure(allowed ? "PLUGIN_DISABLED" : "DENIED"))
        }
      }
    default: throw Failure("DENIED")
    }
  }

  private func recheck(_ job: Job) throws {
    var fd = pollfd(fd: control, events: Int16(POLLIN), revents: 0)
    while poll(&fd, 1, 0) > 0 { try controlEvent() }
    guard allowed, generation == job.generation else { throw Failure("DENIED") }
    guard job.deadline > now else { throw Failure("TIMEOUT") }
  }

  private func page(_ list: [Object], _ key: String, cursor: String?, count: Int) throws -> Object {
    func token(_ index: Int) -> String { "\(generation.uuidString)-\(key)-\(index)" }
    var start = 0
    if let cursor {
      guard let offset = list.indices.dropFirst().first(where: { token($0) == cursor }) else {
        throw Failure("INVALID_INPUT")
      }
      start = offset
    }
    let end = min(list.count, start + count)
    var result: Object = [key: Array(list[start..<end])]
    if end < list.count { result["nextCursor"] = token(end) }
    return result
  }

  private func execute(_ job: Job) throws {
    let name = job.descriptor["name"] as! String
    let action = job.descriptor["actionId"] as! String
    try recheck(job)
    let decoded = try core(["op": action == "text.format_json" ? "format" : "normalize", "name": name, "value": job.arguments])
    let args = decoded["args"] as? Object ?? [:]
    let result: Object
    switch action {
    case "plugin.list":
      let list: [Object] = [
        ["id": "com.oneboard.plugin.text-tools", "version": "1.0.6", "enabled": true],
        ["id": "com.oneboard.plugin.todo", "version": "1.0.3", "enabled": todoEnabled],
      ]
      result = try page(
        list, "plugins", cursor: args["cursor"] as? String, count: args["limit"] as! Int)
    case "text.format_json":
      result = decoded["result"] as! Object
    default:
      result = try store.todo(action: action, args: args, digest: decoded["digest"] as! String) {
        try self.recheck(job)
      }
    }
    guard try core(["op": "check", "name": name, "value": result])["valid"] as? Bool == true else {
      throw Failure("DENIED")
    }
    try succeed(job.id, result)
  }

  private func handle(_ line: Data) throws {
    try handle(line, occupied: { jobs[$0] != nil }, cancel: { key in
      jobs[key] = nil
      scheduler.remove(taskId: key)
    }, list: { cursor in
      let cards = visible.map { item in
        item.filter { ["name", "description", "inputSchema", "outputSchema"].contains($0.key) }
      }
      return try page(cards, "tools", cursor: cursor, count: 2)
    }, call: { id, key, name, arguments in
      guard let item = visible.first(where: { $0["name"] as? String == name }) else {
        return try rpcError(id, -32602, "Invalid params")
      }
      guard scheduler.tryEnqueue(taskId: key) else { return try finish(id, Failure("BUSY")) }
      jobs[key] = Job(id: id, descriptor: item, arguments: arguments, generation: generation, deadline: now + 10)
    })
  }

  func run() throws {
    var bytes = [UInt8](repeating: 0, count: 8192)
    while true {
      var sources = [
        pollfd(fd: control, events: Int16(POLLIN), revents: 0),
        pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
      ]
      let timeout: Int32 = jobs.isEmpty ? -1 : (paused ? 200 : 0)
      if poll(&sources, 2, timeout) < 0 {
        if errno == EINTR { continue }
        throw Failure("DENIED")
      }
      if sources[0].revents != 0 { try controlEvent() }
      if sources[1].revents != 0 {
        let count = Darwin.read(STDIN_FILENO, &bytes, bytes.count)
        if count == 0 { return }
        if count < 0 {
          if errno == EINTR { continue }
          throw Failure("DENIED")
        }
        try consume(Array(bytes.prefix(count)), handle: handle)
      }
      for (key, job) in jobs where job.deadline <= now {
        jobs[key] = nil
        scheduler.remove(taskId: key)
        try finish(job.id, Failure("TIMEOUT"))
      }
      if !paused, let key = scheduler.dequeue(), let job = jobs.removeValue(forKey: key) {
        do { try autoreleasepool { try execute(job) } } catch let error as Failure {
          try finish(job.id, error)
        } catch { try finish(job.id, Failure("OUTCOME_UNKNOWN")) }
      }
    }
  }
}

@main
private enum Main {
  static func main() async {
    signal(SIGPIPE, SIG_IGN)
    do { try await Task.detached { try Host().run() }.value } catch { exit(1) }
  }
}
