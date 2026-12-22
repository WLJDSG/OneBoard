// Fixed AX driver for the disposable app. It never accepts an arbitrary target path or PID.
import AppKit
import Foundation

typealias AX = AXUIElement
let system = AXUIElementCreateSystemWide()
let dir = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
  .deletingLastPathComponent()
let args = Array(CommandLine.arguments.dropFirst())
let work = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
  ".build-work")
guard dir.deletingLastPathComponent().path == work.path,
  dir.lastPathComponent.hasPrefix("mcp-live-"),
  AXIsProcessTrusted(), CGPreflightPostEventAccess()
else { fail("isolated AX driver unavailable") }
#if ONEBOARD_RECORDING_FIXTURE
let expected = dir.appendingPathComponent("home-test/RecordCheck.app")
#else
let expected = dir.appendingPathComponent("home-test/OneBoard.app")
#endif
guard expected.resolvingSymlinksInPath().path == expected.path else { fail("app link") }
func fail(_ why: String) -> Never {
  // Only fixed categories leave the private driver. AX output can contain private values.
  switch why {
  case "isolated AX driver unavailable", "unexpected host", "host exited", "no window",
    "foreground changed", "isolated host not active", "not pressed", "mouse target",
    "test item not shown", "test picker changed", "test item not selected",
    "recording control owner", "recording control unavailable", "recording control",
    "recording source", "recording window list", "recording window geometry",
    "recording source covered", "recording source unavailable", "recording selector",
    "recording selector changed", "recording fixture not active", "selection position", "selection dimensions":
    FileHandle.standardError.write(Data(("driver: " + why + "\n").utf8))
  default:
    #if ONEBOARD_RECORDING_FIXTURE
    if why.hasPrefix("recording source covered ") {
      FileHandle.standardError.write(Data(("driver: " + why + "\n").utf8))
    }
    #endif
    break
  }
  print("FAIL", why)
  fflush(stdout)
  exit(2)
}
func get(_ e: AX, _ key: String) -> CFTypeRef? {
  var v: CFTypeRef?
  guard AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success else { return nil }
  return v
}
func str(_ e: AX, _ key: String) -> String { get(e, key) as? String ?? "" }
func role(_ e: AX) -> String { str(e, "AXRole") }
func label(_ e: AX) -> String {
  ["AXTitle", "AXDescription", "AXValue", "AXHelp", "AXIdentifier", "AXPlaceholderValue"].map {
    str(e, $0)
  }.filter { !$0.isEmpty }.joined(separator: " ")
}
func title(_ e: AX) -> String { str(e, "AXTitle") }
func flag(_ e: AX, _ key: String) -> Bool { (get(e, key) as? Bool) == true }
func child(_ e: AX, _ key: String) -> AX? {
  guard let a = get(e, key), CFGetTypeID(a) == AXUIElementGetTypeID() else { return nil }
  return (a as! AX)
}
func list(_ e: AX, _ key: String = "AXChildren") -> [AX] { get(e, key) as? [AX] ?? [] }
func nodes(_ e: AX, _ depth: Int = 10) -> [AX] {
  guard depth > 0 else { return [e] }
  return [e] + list(e).prefix(200).flatMap { nodes($0, depth - 1) }
}
func parent(_ e: AX) -> AX? { child(e, "AXParent") }
func lineage(_ element: AX) -> [AX] {
  var result = [element]
  for _ in 0..<13 {
    guard let prev = result.last, let par = parent(prev), !CFEqual(prev, par) else { break }
    result.append(par)
    if role(par) == "AXApplication" { break }
  }
  return result
}
func pos(_ e: AX) -> CGPoint {
  var p = CGPoint.zero
  if let v = get(e, "AXPosition"), CFGetTypeID(v) == AXValueGetTypeID() {
    AXValueGetValue(v as! AXValue, .cgPoint, &p)
  }
  return p
}
func size(_ e: AX) -> CGSize {
  var s = CGSize.zero
  if let v = get(e, "AXSize"), CFGetTypeID(v) == AXValueGetTypeID() {
    AXValueGetValue(v as! AXValue, .cgSize, &s)
  }
  return s
}
func frame(_ e: AX) -> CGRect { CGRect(origin: pos(e), size: size(e)) }
func center(_ e: AX) -> CGPoint {
  let f = frame(e)
  return .init(x: f.midX, y: f.midY)
}
func hit(_ p: CGPoint) -> AX? {
  var element: AX?
  AXUIElementCopyElementAtPosition(system, Float(p.x), Float(p.y), &element)
  return element
}
func pid(_ e: AX) -> pid_t {
  var id: pid_t = 0
  AXUIElementGetPid(e, &id)
  return id
}
func app(_ p: pid_t) -> AX {
  let a = AXUIElementCreateApplication(p)
  AXUIElementSetMessagingTimeout(a, 0.6)
  return a
}
func nap(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
func action(_ e: AX, _ id: String = "AXPress") -> Bool {
  AXUIElementPerformAction(e, id as CFString) == .success
}
func actions(_ e: AX) -> [String] {
  var a: CFArray?
  AXUIElementCopyActionNames(e, &a)
  return a as? [String] ?? []
}

let id = try String(contentsOf: dir.appendingPathComponent("host-pid"), encoding: .utf8)
let current: NSRunningApplication = {
  guard let process = Int32(id), let app = NSRunningApplication(processIdentifier: process),
    app.bundleURL?.path == expected.path
  else { fail("unexpected host") }
  return app
}()
let pidApp = current.processIdentifier
func key(_ code: CGKeyCode, _ flags: CGEventFlags = [], to target: pid_t) {
  for down in [true, false] {
    guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else {
      fail("key event")
    }
    e.flags = flags
    e.postToPid(target)
    nap(0.05)
  }
}
func click(_ p: CGPoint) {
  for t: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] {
    guard current.isActive, let element = hit(p), pid(element) == pidApp,
      let event = CGEvent(
        mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)
    else { fail("mouse target") }
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    // Native menu tracking requires an actual mouse event. Recheck the hit target for each event.
    event.post(tap: .cghidEventTap)
    nap(0.08)
  }
}
let ui = app(pidApp)
func windows() -> [AX] { list(ui, "AXWindows") }
func focused() -> AX {
  let w = windows()
  guard let window = w.first(where: { str($0, "AXIdentifier") == "SettingsWindow" }) ?? w.first
  else { fail("no window") }
  return nodes(window, 5).first(where: { role($0) == "AXSheet" }) ?? window
}
func matches(_ e: AX, _ s: String) -> Bool {
  ["AXTitle", "AXDescription", "AXValue", "AXHelp", "AXIdentifier", "AXPlaceholderValue"].contains {
    str(e, $0) == s
  }
}
func locate(_ s: String) -> AX {
  let tree = nodes(focused(), 22)
  if let v = tree.first(where: { matches($0, s) && actions($0).contains("AXPress") }) { return v }
  if let v = tree.first(where: { matches($0, s) }) {
    return lineage(v).first(where: { actions($0).contains("AXPress") }) ?? v
  }
  if let v = tree.first(where: { label($0).contains(s) && actions($0).contains("AXPress") }) {
    return v
  }
  fail("not found " + s)
}
func describe(_ e: AX) -> String {
  let r = frame(e)
  return "\(role(e)) \(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height)) "
    + String(label(e).prefix(76))
}
func cmdkey(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
  guard current.isActive else { fail("foreground changed") }
  key(code, flags, to: pidApp)
}
func activateIsolatedHost() {
  let deadline = ProcessInfo.processInfo.systemUptime + 9
  repeat {
    guard !current.isTerminated, current.bundleURL?.path == expected.path else { fail("host exited") }
    if current.isFinishedLaunching {
      if !current.isActive { current.activate(options: []) }
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.36))
      if current.isActive { return }
    } else {
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
    }
  } while ProcessInfo.processInfo.systemUptime < deadline
  fail("isolated host not active")
}
// AppKit can preselect a row when a menu opens under the pointer. Select by the
// fixture title and owner, never by a fixed number of arrow keys or an unverified hit.
func pickTestItem(_ name: String) {
  guard ["m3-temporary-authorization-item", "m3-peer-authorization-item"].contains(name)
  else { fail("test picker changed") }
  activateIsolatedHost()
  let picker = locate("所有由该客户端创建的待办（需确认）")
  let anchor = center(picker)
  guard let target = hit(anchor), pid(target) == pidApp,
    lineage(target).contains(where: { CFEqual($0, picker) })
  else { fail("test picker changed") }
  click(anchor)
  func isExpected(_ e: AX) -> Bool {
    role(e) == "AXMenuItem" && pid(e) == pidApp && flag(e, "AXEnabled")
      && title(e).hasSuffix(" · " + name)
  }
  // NSMenu can be tracked outside AXWindows. Only inspect items owned by this copy.
  func menuItem() -> AX? {
    if let element = child(ui, "AXFocusedUIElement"), pid(element) == pidApp {
      for menu in lineage(element).prefix(4) where role(menu) == "AXMenu" {
        if let item = list(menu).first(where: isExpected) { return item }
      }
    }
    for step in 1...14 {
      for side in [-1, 1] {
        let p = CGPoint(x: anchor.x, y: anchor.y + CGFloat(side * step * 8))
        if let el = hit(p), pid(el) == pidApp,
          let item = lineage(el).first(where: isExpected) { return item }
      }
    }
    return nil
  }
  for _ in 0..<8 {
    nap(0.12)
    guard current.isActive else { fail("foreground changed") }
    if let item = menuItem() {
      guard action(item) else { fail("test item not selected") }
      nap(0.4)
      return
    }
  }
  fail("test item not shown")
}
for arg in args {
  let v = arg.components(separatedBy: "=")
  let s = v.count > 1 ? v[1] : ""
  switch v[0] {
  #if ONEBOARD_RECORDING_FIXTURE
  case "record":
    recordInteraction(s)
  #endif
  #if ONEBOARD_UI_FIXTURE
  case "exercise":
    runInteraction(s)
  #endif
  case "activate":
    activateIsolatedHost()
  case "pick":
    pickTestItem(s)
  case "open":
    activateIsolatedHost()
    if !windows().contains(where: { str($0, "AXIdentifier") == "SettingsWindow" }) {
      cmdkey(43, .maskCommand)
      nap(1.0)
    }
  case "windows": for w in windows() { print(describe(w)) }
  case "dump":
    let w = focused()
    print("current", describe(w))
    for e in nodes(w, 24)
    where [
      "AXButton", "AXStaticText", "AXCheckBox", "AXTextField", "AXRadioButton", "AXPopUpButton",
      "AXSwitch", "AXMenuItem", "AXTabGroup", "AXSheet",
    ].contains(role(e)) && (s.isEmpty || label(e).contains(s)) { print(describe(e)) }
  case "press", "click":
    guard s.hasPrefix("access.") || ["授权", "AI 工具访问", "所有由该客户端创建的待办（需确认）"].contains(s) else {
      fail("unsupported control")
    }
    let e = locate(s)
    print(v[0], describe(e), actions(e).prefix(4))
    if v[0] == "press" { guard action(e) else { fail("not pressed") } }
    if v[0] == "click" {
      let p = center(e)
      guard let el = hit(p), pid(el) == pidApp else { fail("not test host") }
      click(p)
    }
    nap(0.17)
  case "wait": nap(Double(s) ?? 0.35)
  case "down":
    cmdkey(125)
    nap(0.18)
  case "enter":
    cmdkey(36)
    nap(0.28)
  case "esc":
    cmdkey(53)
    nap(0.35)
  case "close":
    cmdkey(13, .maskCommand)
    nap(0.5)
  case "quit": print("quit", current.terminate())
  default: fail("bad action")
  }
}
