#!/usr/bin/env python3
"""Verify production scroll handling reaches a real AppKit window; restore cursor on exit."""
from pathlib import Path
from mouse_scroll_fixture import runtime_stubs
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = "\n".join((root / "OneBoard/Modules/MouseScrolling" / name).read_text() for name in [
    "MouseScrollConfiguration.swift", "MouseScrollService.swift"
])
# Isolate fixture output from a concurrently running installed OneBoard.
source = source.replace('0x4F4E4542534352', '0x4F4E4542544553')
source += runtime_stubs()
source += r'''
extension Notification.Name {
 static let permissionFlowCompleted = Notification.Name("fixturePermission")
 static let systemCapabilityStatusDidChange = Notification.Name("fixtureCapability")
}
extension MouseScrollService {
 func fixtureInput(_ event: CGEvent) {
  configuration.enabled = true
  configuration.smooth = true
  configuration.reverse = ProcessInfo.processInfo.environment["ONEBOARD_SCROLL_REVERSE"] == "1"
  permissionCheckedAt = ProcessInfo.processInfo.systemUptime
  if let response = handle(type: .scrollWheel, event: event)?.takeUnretainedValue() {
   response.post(tap: .cgSessionEventTap)
  }
 }
}
final class ScrollReceiver: NSView {
 var count = 0
 var distance = 0.0
 override func scrollWheel(with event: NSEvent) {
  guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) == MouseScrollService.eventMarker else { return }
  count += 1; distance += event.scrollingDeltaY
 }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: CGRect(x:100,y:100,width:400,height:300),styleMask:[.titled],backing:.buffered,defer:false)
window.isReleasedWhenClosed = false
let receiver = ScrollReceiver(frame:window.contentLayoutRect)
window.contentView = receiver
window.orderFrontRegardless()
DispatchQueue.main.asyncAfter(deadline:.now()+1) {
 MainActor.assumeIsolated {
 let e = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:2,wheel1:3,wheel2:0,wheel3:0)!
 e.location = CGPoint(x:window.frame.midX,y:NSScreen.screens[0].frame.maxY-window.frame.midY)
 let oldCursor = CGEvent(source:nil)!.location
 CGWarpMouseCursorPosition(e.location)
 e.setIntegerValueField(.eventTargetUnixProcessID,value:Int64(getpid()))
 e.setIntegerValueField(.mouseEventWindowUnderMousePointer,value:Int64(window.windowNumber))
 let service = MouseScrollService.shared
 service.fixtureInput(e)
 DispatchQueue.main.asyncAfter(deadline:.now()+1) {
  print("DELIVERY", receiver.count, receiver.distance)
  if receiver.count > 1 && abs(receiver.distance - (service.configuration.reverse ? -30 : 30)) < 0.001 { print("SCROLL DELIVERY PASS") }
  CGWarpMouseCursorPosition(oldCursor)
  service.stop()
  app.terminate(nil)
 }
 }
}
app.run()

'''
with tempfile.TemporaryDirectory(prefix="oneboard-scroll-delivery-") as directory:
    path = Path(directory) / "main.swift"
    path.write_text(source)
    result = subprocess.run(["swift", str(path)], text=True, capture_output=True, timeout=40)
    print(result.stdout, end="")
    print(result.stderr, end="")
    raise SystemExit(0 if result.returncode == 0 and "SCROLL DELIVERY PASS" in result.stdout else 1)
