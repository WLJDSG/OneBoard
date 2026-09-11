#!/usr/bin/env python3
"""Drive sustained wheel input through the production service and a real NSScrollView."""
from pathlib import Path
from mouse_scroll_fixture import runtime_stubs
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
folder = Path(os.environ.get("ONEBOARD_SCROLL_SOURCE", root / "OneBoard/Modules/MouseScrolling"))
source = "\n".join((folder / name).read_text() for name in ["MouseScrollConfiguration.swift", "MouseScrollService.swift"])
# Isolate fixture output from a concurrently running installed OneBoard.
source = source.replace('0x4F4E4542534352', '0x4F4E4542544553')
source += runtime_stubs()
source += r'''
extension Notification.Name {
 static let permissionFlowCompleted = Notification.Name("fixturePermission")
 static let systemCapabilityStatusDidChange = Notification.Name("fixtureCapability")
}
extension MouseScrollService {
 func prepareCadence() {
  configuration = MouseScrollConfiguration()
  configuration.enabled = true
  if let speed = ProcessInfo.processInfo.environment["ONEBOARD_SCROLL_SPEED"].flatMap(Double.init) { configuration.speed = speed }
  if let duration = ProcessInfo.processInfo.environment["ONEBOARD_SCROLL_DURATION"].flatMap(Double.init) { configuration.duration = duration }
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
let window = NSWindow(contentRect: CGRect(x:100,y:100,width:400,height:300),styleMask:.titled,backing:.buffered,defer:false)
window.isReleasedWhenClosed = false
let scroll = Receiver(frame: window.contentLayoutRect)
scroll.documentView = Document(frame:CGRect(x:0,y:0,width:400,height:20000))
scroll.hasVerticalScroller = true
scroll.verticalScrollElasticity = .none
window.contentView = scroll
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
  input.location = CGPoint(x:window.frame.midX,y:NSScreen.screens[0].frame.maxY-window.frame.midY)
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
  try? await Task.sleep(for:.milliseconds(700))
  let expected = service.configuration.distance(30) * 120
  let stale = zip(scroll.timestamps,scroll.timestamps.dropFirst()).filter { $0 >= $1 }.count
  let moved = startPosition - scroll.contentView.bounds.minY
  print("CADENCE during",during,"total",scroll.distance,"frames",scroll.count,"stale_timestamps",stale,"page_moved",moved)
  guard during > abs(expected) * 0.72, abs(scroll.distance-expected)<0.01, stale == 0, abs(moved-expected)<2 else {
   print("CADENCE FAIL"); return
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
