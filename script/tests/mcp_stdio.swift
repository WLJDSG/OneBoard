// Test-only MCP transport. Both the isolated and signed-plugin hosts use the same wire format.
import Foundation
import Darwin

typealias Object = [String: Any]

struct Failure: Error {
  let code: String
  let detail: Object
  init(_ code: String, _ detail: Object = [:]) {
    self.code = code
    self.detail = detail
  }
}

private func requestKey(_ value: Any?) -> String? {
  if let string = value as? String, string.utf8.count <= 128 { return "s-" + string }
  guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
    let integer = value as? Int, (-9_007_199_254_740_991...9_007_199_254_740_991).contains(integer)
  else { return nil }
  return "n-" + String(integer)
}

class MCPTestWire {
  private var initialized = false
  private(set) var ready = false
  let limit: Int
  private var line = Data()
  private var oversized = false

  private let output: FileHandle

  init(limit: Int, output: FileHandle = .standardOutput) {
    self.limit = limit
    self.output = output
  }

  func consume(_ bytes: [UInt8], handle: (Data) throws -> Void) throws {
    for byte in bytes {
      if byte == 10 {
        if oversized { try rpcError(nil, -32600, "Frame too large") }
        else { try autoreleasepool { try handle(line) } }
        line.removeAll(keepingCapacity: true)
        oversized = false
      } else if line.count < limit { line.append(byte) }
      else { oversized = true }
    }
  }

  func emit(_ fields: Object) throws {
    var object = fields
    object["jsonrpc"] = "2.0"
    var line = try JSONSerialization.data(
      withJSONObject: object, options: [.withoutEscapingSlashes])
    guard line.count <= limit else { throw Failure("INVALID_INPUT") }
    line.append(10)
    try output.write(contentsOf: line)
  }

  func rpcError(_ id: Any?, _ code: Int, _ message: String) throws {
    try emit(["id": id ?? NSNull(), "error": ["code": code, "message": message]])
  }

  func finish(_ id: Any, _ failure: Failure) throws {
    var error = failure.detail
    error["code"] = failure.code
    error["requestID"] = id
    error["retryable"] = failure.code == "BUSY"
    error["nextStep"] =
      failure.code == "BUSY" ? "Wait before retrying." : "Check input, state and access."
    let text = String(decoding: try JSONSerialization.data(withJSONObject: error), as: UTF8.self)
    try emit([
      "id": id,
      "result": ["isError": true, "content": [["type": "text", "text": text]]] as Object,
    ])
  }

  func succeed(_ id: Any, _ result: Object) throws {
    let text = String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)
    let payload: Object = [
      "isError": false, "structuredContent": result,
      "content": [["type": "text", "text": text]],
    ]
    do { try emit(["id": id, "result": payload]) }
    catch let error as Failure { try finish(id, error) }
  }

  func handle(_ line: Data, occupied: (String) -> Bool, cancel: (String) -> Void,
              list: (String?) throws -> Object,
              call: (Any, String, String, Object) throws -> Void) throws {
    guard String(data: line, encoding: .utf8) != nil,
      let json = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed)
    else { return try rpcError(nil, -32700, "Parse error") }
    guard let request = json as? Object, request["jsonrpc"] as? String == "2.0",
      let method = request["method"] as? String
    else { return try rpcError(nil, -32600, "Invalid request") }
    let params = request["params"] as? Object ?? [:]
    guard let id = request["id"] else {
      if method == "notifications/initialized", initialized { ready = true }
      if method == "notifications/cancelled", ready, let key = requestKey(params["requestId"]) {
        cancel(key)
      }
      return
    }
    guard let key = requestKey(id), !occupied(key) else {
      return try rpcError(nil, -32600, "Invalid request")
    }
    func invalid() throws { try rpcError(id, -32602, "Invalid params") }
    guard request["params"] == nil || request["params"] is Object else { return try invalid() }
    if method == "ping" { return try emit(["id": id, "result": Object()]) }
    if method == "initialize" {
      guard !initialized, params["protocolVersion"] is String,
        params["capabilities"] is Object, let client = params["clientInfo"] as? Object,
        client["name"] is String, client["version"] is String
      else { return try invalid() }
      initialized = true
      let hello: Object = [
        "protocolVersion": "2025-11-25", "serverInfo": ["name": "OneBoardFixture", "version": "1"],
        "capabilities": ["tools": ["listChanged": true]],
      ]
      return try emit(["id": id, "result": hello])
    }
    guard ready else { return try rpcError(id, -32002, "Not initialized") }
    switch method {
    case "tools/list":
      guard params["cursor"] == nil || params["cursor"] is String else { return try invalid() }
      guard let page = try? list(params["cursor"] as? String) else { return try invalid() }
      try emit(["id": id, "result": page])
    case "tools/call":
      guard let name = params["name"] as? String,
            params["arguments"] == nil || params["arguments"] is Object,
            params.keys.allSatisfy({ ["name", "arguments", "_meta"].contains($0) }) else { return try invalid() }
      try call(id, key, name, params["arguments"] as? Object ?? [:])
    default: try rpcError(id, -32601, "Method not found")
    }
  }
}
