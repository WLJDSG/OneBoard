#!/usr/bin/env python3
"""Verify smooth wheel tails never transfer between two NSScrollViews in one window."""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
folder = Path(os.environ.get("ONEBOARD_SCROLL_SOURCE", root / "OneBoard/Modules/MouseScrolling"))
source = "\n".join((folder / name).read_text() for name in ["MouseScrollConfiguration.swift", "MouseScrollService.swift"])
# Isolate fixture output from a concurrently running installed OneBoard.
source = source.replace('0x4F4E4542534352', '0x4F4E4542544553')
source += r'''
extension Notification.Name {
 static let permissionFlowCompleted = Notification.Name("fixturePermission")
 static let systemCapabilityStatusDidChange = Notification.Name("fixtureCapability")
}
extension MouseScrollService {
 func prepareCadence() {
  configuration = MouseScrollConfiguration()
  configuration.enabled = true
  configuration.reverse = ProcessInfo.processInfo.environment["ONEBOARD_SCROLL_REVERSE"] == "1"
  permissionCheckedAt = ProcessInfo.processInfo.systemUptime
 }
 func inputCadence(_ event: CGEvent) {
  let input = event.copy()!
  if let response = handle(type: .scrollWheel, event: input)?.takeUnretainedValue() {
   response.post(tap: .cgSessionEventTap)
  }
 }
}
final class Document: NSView { override var isFlipped: Bool { true } }
final class Receiver: NSScrollView {
 var distance = 0.0
 var count = 0
 var timestamps: [TimeInterval] = []
 override func scrollWheel(with event: NSEvent) {
  guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == MouseScrollService.eventMarker else { return }
  distance += event.scrollingDeltaY
  count += 1
  timestamps.append(event.timestamp)
  super.scrollWheel(with: event)
 }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: CGRect(x:100,y:100,width:800,height:300),styleMask:.titled,backing:.buffered,defer:false)
window.isReleasedWhenClosed = false
let container = NSView(frame: window.contentLayoutRect)
let scroll = Receiver(frame: CGRect(x:0,y:0,width:400,height:300))
let left = Receiver(frame: CGRect(x:400,y:0,width:400,height:300))
left.documentView = Document(frame:CGRect(x:0,y:0,width:400,height:20000))
container.addSubview(scroll)
container.addSubview(left)
scroll.documentView = Document(frame:CGRect(x:0,y:0,width:400,height:20000))
scroll.hasVerticalScroller = true
scroll.verticalScrollElasticity = .none
window.contentView = container
window.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
 Task { @MainActor in
  let originalCursor = CGEvent(source:nil)!.location
  let service = MouseScrollService.shared
  defer { service.stop(); CGWarpMouseCursorPosition(originalCursor); window.orderOut(nil); app.terminate(nil) }
  scroll.contentView.scroll(to:CGPoint(x:0,y:10000))
  scroll.reflectScrolledClipView(scroll.contentView)
  let startPosition = scroll.contentView.bounds.minY
  let input = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:2,wheel1:3,wheel2:0,wheel3:0)!
  input.location = CGPoint(x:window.frame.minX+200,y:NSScreen.screens[0].frame.maxY-window.frame.midY)
  input.setIntegerValueField(.eventTargetUnixProcessID,value:Int64(getpid()))
  input.setIntegerValueField(.mouseEventWindowUnderMousePointer,value:Int64(window.windowNumber))
  CGWarpMouseCursorPosition(input.location)
  service.prepareCadence()
  let start = ProcessInfo.processInfo.systemUptime
  for index in 0..<120 {
   let due = start + Double(index) / 120
   let wait = due - ProcessInfo.processInfo.systemUptime
   if wait > 0 { try? await Task.sleep(for:.seconds(wait)) }
   input.timestamp = DispatchTime.now().uptimeNanoseconds
   service.inputCadence(input)
  }
  let during = abs(scroll.distance)
  let movedPointer = CGPoint(x:input.location.x+400,y:input.location.y+30)
  CGWarpMouseCursorPosition(movedPointer)
  try? await Task.sleep(for:.milliseconds(200))
  let observedPointer = CGEvent(source:nil)!.location
  let pointerError = hypot(observedPointer.x-movedPointer.x,observedPointer.y-movedPointer.y)
  print("POINTER drift",pointerError)
  try? await Task.sleep(for:.milliseconds(500))
  let expected = service.configuration.reverse ? -3600.0 : 3600.0
  print("OTHER PANEL",left.count,left.distance)
  let stale = zip(scroll.timestamps,scroll.timestamps.dropFirst()).filter { $0 >= $1 }.count
  let moved = startPosition - scroll.contentView.bounds.minY
  print("CADENCE during",during,"total",scroll.distance,"frames",scroll.count,"stale_timestamps",stale,"page_moved",moved)
  guard pointerError < 2, during > 2600, left.count == 0, abs(scroll.distance)<abs(expected), stale == 0, abs(moved-scroll.distance)<2 else {
   print("CADENCE FAIL"); return
  }
  input.location = movedPointer
  service.inputCadence(input)
  try? await Task.sleep(for:.milliseconds(700))
  guard left.count > 1, abs(left.distance - (service.configuration.reverse ? -30 : 30)) < 0.01 else {
   print("NEW INPUT FAIL",left.count,left.distance); return
  }
  print("CADENCE PASS")
 }
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix="oneboard-scroll-cadence-") as directory:
    path = Path(directory) / "main.swift"
    path.write_text(source)
    result = subprocess.run(["swift", str(path)], text=True, capture_output=True, timeout=45)
    print(result.stdout, end="")
    print(result.stderr, end="")
    raise SystemExit(0 if result.returncode == 0 and "CADENCE PASS" in result.stdout else 1)
