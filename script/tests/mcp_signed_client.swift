// 独立 macOS MCP 客户端。只向 .build-work 下的隔离应用发送固定用例，不载入宿主模块。
import Foundation
import Darwin

typealias Object = [String: Any]

func check(_ ok: Bool, _ step: String) {
    guard ok else { FileHandle.standardError.write(Data(("failed: " + step + "\n").utf8)); exit(2) }
}

func pause(_ step: String) {
    print(step)
    fflush(stdout)
    check(readLine() == "go", "test driver")
}

signal(SIGPIPE, SIG_IGN)
let work = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent(".build-work").resolvingSymlinksInPath()
check(CommandLine.arguments.count == 2, "expected isolated app")
let app = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
check(app.path.hasPrefix(work.path + "/") && app.lastPathComponent == "OneBoard.app", "isolated app")
let bridge = Process()
bridge.executableURL = app.appendingPathComponent("Contents/Helpers/OneBoardMCP")
var pair = [Int32](repeating: -1, count: 2)
check(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0, "socketpair")
let client = FileHandle(fileDescriptor: pair[0], closeOnDealloc: true)
let child = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
_ = fcntl(pair[0], F_SETFD, FD_CLOEXEC)
bridge.standardInput = child
bridge.standardOutput = child
try bridge.run()
try child.close()
defer { try? client.close(); if bridge.isRunning { bridge.terminate() } }

var buffer = Data()
func next() throws -> Object {
    while buffer.count <= 262_144 {
        if let end = buffer.firstIndex(of: 10) {
            let result = try JSONSerialization.jsonObject(with: buffer.prefix(upTo: end)) as? Object
            buffer.removeSubrange(...end)
            return result ?? [:]
        }
        var p = pollfd(fd: pair[0], events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, 12_000) > 0 else { break }
        var chunk = [UInt8](repeating: 0, count: 4096)
        let count = Darwin.read(pair[0], &chunk, chunk.count)
        guard count > 0 else { break }
        buffer.append(contentsOf: chunk.prefix(count))
    }
    return [:]
}

func send(_ method: String, _ id: Int? = nil, _ params: Object = [:]) throws {
    var object: Object = ["jsonrpc": "2.0", "method": method, "params": params]
    if let id { object["id"] = id }
    let data = try JSONSerialization.data(withJSONObject: object) + Data([10])
    try client.write(contentsOf: data)
}

func answer(_ id: Int) throws -> Object {
    var object = try next()
    while object["method"] as? String == "notifications/tools/list_changed" { object = try next() }
    check(object["id"] as? Int == id, "reply id \(id)")
    return object
}

func list(_ id: Int, _ expected: Set<String>) throws {
    try send("tools/list", id)
    let result = try answer(id)["result"] as? Object
    let names = (result?["tools"] as? [Object])?.compactMap { $0["name"] as? String }
    check(names.map(Set.init) == expected, "filtered catalog \(id)")
}

func tool(_ id: Int, name: String, args: Object) throws {
    try send("tools/call", id, ["name": name, "arguments": args])
}

func success(_ id: Int) throws -> Object {
    let result = try answer(id)["result"] as? Object
    check(result?["isError"] as? Bool == false, "tool \(id)")
    let content = result?["structuredContent"] as? Object
    check(content != nil, "structured result")
    return content ?? [:]
}

func denied(_ id: Int, _ code: String = "DENIED") throws {
    let result = try answer(id)["result"] as? Object
    let content = result?["content"] as? [Object]
    check(result?["isError"] as? Bool == true && content?.first?["text"] as? String == code, "denial \(id)")
}

let format = "oneboard_text_format_json", plugins = "oneboard_plugin_list"
let create = "oneboard_todo_create", get = "oneboard_todo_get", complete = "oneboard_todo_set_completed"
let peer = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent == "mcp-signed-peer"
let title = peer ? "m3-peer-authorization-item" : "m3-temporary-authorization-item"
let token = UUID().uuidString
try send("initialize", 1, ["protocolVersion": "2025-11-25", "capabilities": Object(),
                           "clientInfo": ["name": "ignored-display-name", "version": "1.0"]])
let initReply = try answer(1)["result"] as? Object
let instructions = initReply?["instructions"] as? String ?? ""
check(!instructions.contains("pairing code"), "unexpected pairing")
try send("notifications/initialized")
let scenario = ProcessInfo.processInfo.environment["FIXTURE_SCENARIO"]
let allTools: Set<String> = [
    format, plugins, create, get, complete,
    "oneboard_host_status", "oneboard_host_open", "oneboard_host_set_appearance",
    "oneboard_text_transform", "oneboard_text_open_tool", "oneboard_todo_list",
]
if scenario == "restore" {
    try list(2, allTools)
    for id in [20, 21] {
        try tool(id, name: create, args: ["text": "m3-local-only", "idempotencyKey": UUID().uuidString])
        check(try success(id)["revision"] as? Int == 1, "local write without another prompt")
    }
    exit(0)
}
try list(2, allTools)
if scenario == "basic" { exit(0) }
if scenario == "remember" {
    pause("remember")
    try list(3, allTools.subtracting([get, complete]))
    exit(0)
}
for (index, method) in ["debug/grant", "test/reset", "test/injectFault", "clientConfig"].enumerated() {
    let number = index + 100
    try send(method, number, ["test": true, "authorized": true])
    check((try answer(number)["error"] as? Object)?["code"] as? Int == -32601, "test method not supported")
}
try send("tools/call", 105, ["name": create, "arguments": ["text": title, "idempotencyKey": token, "test": true]])
try denied(105, "INVALID_INPUT")
pause("manage")
try list(3, allTools.subtracting([get, complete]))
try tool(4, name: plugins, args: [:])
let inventory = try success(4)["plugins"] as? [Object] ?? []
check(inventory.count >= 2 && inventory.allSatisfy { Set($0.keys) == ["id", "version", "enabled"] }, "inventory shape")
try tool(5, name: complete, args: ["id": "foreign", "completed": true, "expectedRevision": 1, "idempotencyKey": token])
check((try answer(5)["error"] as? Object)?["code"] as? Int == -32602, "no sibling write permission")
let values: Object = ["text": title, "idempotencyKey": token]
try tool(6, name: create, args: values)
pause("deny-create")
try denied(6)
try tool(7, name: create, args: values)
pause("cancel-create")
try send("notifications/cancelled", nil, ["requestId": 7])
try send("ping", 8)
check(try answer(8)["result"] != nil, "cancelled preview")
try tool(9, name: create, args: values)
let changed: Object = ["text": "m3-changed-not-approved", "idempotencyKey": token]
pause("preview-create")
try tool(9, name: create, args: changed)
check((try answer(9)["error"] as? Object)?["code"] as? Int == -32600, "pending request cannot be replaced")
pause("allow-create")
let record = try success(9)
let item = record["id"] as? String ?? ""
check(!item.isEmpty && record["revision"] as? Int == 1 && record["text"] == nil, "write receipt")
try tool(109, name: create, args: changed)
pause(peer ? "deny-changed" : "expire-changed")
try denied(109, peer ? "DENIED" : "TIMEOUT")
pause("select-item")
try send("tools/list", 10)
let selectedList = ((try answer(10)["result"] as? Object)?["tools"] as? [Object])?.compactMap { $0["name"] as? String } ?? []
check(Set(selectedList).isSuperset(of: [get, complete]) && !selectedList.contains(create), "filtered catalog 10")
// 由测试驱动通过控制管道传递另一签名主体已经提交的公开记录 ID。
let outside = peer ? readLine() ?? "" : UUID().uuidString
check(!outside.isEmpty && outside != item, "distinct record")
try tool(11, name: get, args: ["id": outside])
try denied(11)
try tool(111, name: complete, args: ["id": outside, "completed": false, "expectedRevision": 2,
                                     "idempotencyKey": UUID().uuidString])
try denied(111)
try tool(12, name: get, args: ["id": item])
pause("allow-read")
check(try success(12)["text"] as? String == title, "read selected item")
try tool(13, name: complete, args: ["id": item, "completed": true, "expectedRevision": 1, "idempotencyKey": token])
pause("allow-change")
let result = try success(13)
check(result["completed"] as? Bool == true && result["revision"] as? Int == 2, "revision advanced")
try tool(14, name: complete, args: ["id": item, "completed": false, "expectedRevision": 1, "idempotencyKey": "stale"])
try denied(14, "CONFLICT")
try tool(15, name: complete, args: ["id": item, "completed": false, "expectedRevision": 2, "idempotencyKey": "revoke"])
pause("revoke-while-pending")
var event = pollfd(fd: pair[0], events: Int16(POLLIN), revents: 0)
check(poll(&event, 1, 5000) > 0, "disconnect timeout")
check(try client.read(upToCount: 1) == nil, "transport closed")
print("passed")
