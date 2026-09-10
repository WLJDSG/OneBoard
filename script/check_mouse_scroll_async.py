#!/usr/bin/env python3
"""Exercise delayed cross-process target validation without posting desktop input."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
folder = root / "OneBoard/Modules/MouseScrolling"
source = "\n".join((folder / name).read_text() for name in ["MouseScrollConfiguration.swift", "MouseScrollService.swift"])
source = source.replace("let app = AXUIElementCreateApplication(pid)", "if true { precondition(!Thread.isMainThread); Thread.sleep(forTimeInterval: 0.04); return .remote(AXUIElementCreateApplication(point.x < 1000 ? 1 : 2)) }; let app = AXUIElementCreateApplication(pid)")
source = source.replace("guard let list = CGWindowListCopyWindowInfo", "if true { return 42 }; guard let list = CGWindowListCopyWindowInfo")
source = source.replace("CGEvent(source: nil)?.location", "Optional(fixturePointer)")
source = source.replace("event.post(tap: .cgSessionEventTap)", "fixtureDelivered += Int(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))")
source += r'''
@MainActor var fixturePointer = CGPoint(x:500,y:300)
@MainActor var fixtureDelivered = 0
extension Notification.Name {
 static let permissionFlowCompleted = Notification.Name("fixturePermission")
 static let systemCapabilityStatusDidChange = Notification.Name("fixtureCapability")
}
extension MouseScrollService {
 func prepareFixture() {
  configuration = MouseScrollConfiguration()
  configuration.enabled = true
  permissionCheckedAt = ProcessInfo.processInfo.systemUptime
 }
 func fixtureTick() { tick() }
 func fixtureFirstFrame() {
  precondition(regionLookup != nil && !regionReady, "Must exercise a pending AX query")
  advanceFrame(at: ProcessInfo.processInfo.systemUptime + 1.0 / 60.0) { x, y in post(x: x, y: y) }
 }
 func fixtureInput() {
  let event = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:3,wheel2:0,wheel3:0)!
  event.location = fixturePointer
  let pid = NSWorkspace.shared.runningApplications.first { $0.processIdentifier > 1 && $0.processIdentifier != getpid() && !$0.isTerminated }!.processIdentifier
  event.setIntegerValueField(.eventTargetUnixProcessID,value:Int64(pid))
  if let response = handle(type:.scrollWheel,event:event)?.takeUnretainedValue() {
   precondition(response.getIntegerValueField(.eventSourceUserData) == Self.eventMarker)
   fixtureDelivered += Int(response.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
  }
 }
}
let app = NSApplication.shared
Task { @MainActor in
 let service = MouseScrollService.shared
 service.prepareFixture()
 service.fixtureInput()
 precondition(fixtureDelivered == 0, "Smooth input must not jump most of its distance at once")
 service.fixtureFirstFrame()
 precondition(fixtureDelivered > 0, "First frame waited for AX: no response at 16ms")
 service.stop()
 fixtureDelivered = 0
 service.prepareFixture()
 service.fixtureInput()
 fixturePointer.x += 1
 service.fixtureInput()
 try? await Task.sleep(for:.milliseconds(700))
 precondition(fixtureDelivered == 60, "Same-region input lost: \(fixtureDelivered)")
 service.stop()
 fixtureDelivered = 0
 fixturePointer.x = 500
 service.prepareFixture()
 service.fixtureInput()
 fixturePointer.x = 1500
 service.fixtureInput()
 try? await Task.sleep(for:.milliseconds(700))
 precondition(fixtureDelivered == 30, "New-region input lost or old tail leaked: \(fixtureDelivered)")
 service.stop()
 fixtureDelivered = 0
 service.prepareFixture()
 service.fixtureInput()
 let immediate = fixtureDelivered
 service.stop()
 try? await Task.sleep(for:.milliseconds(150))
 precondition(fixtureDelivered == immediate, "Cancelled lookup resurrected scrolling")
 service.stop()
 fixtureDelivered = 0
 fixturePointer.x = 500
 service.prepareFixture()
 for index in 0..<120 {
  fixturePointer.x = 500 + Double(index % 2) * 5
  service.fixtureInput()
  try? await Task.sleep(for:.milliseconds(8))
  service.fixtureTick()
 }
 let during = fixtureDelivered
 precondition(during >= 2600, "Sustained input must respond during rolling, not after release")
 for _ in 0..<70 {
  try? await Task.sleep(for:.milliseconds(10))
  service.fixtureTick()
 }
 precondition(fixtureDelivered == 3600, "Moving-pointer distance lost or still queued: \(fixtureDelivered)")
 service.stop()
 print("SUSTAINED during",during,"total",fixtureDelivered)
 print("ASYNC PASS: smooth first frame, same region 60, new region 30, no tail after cancellation")
 app.terminate(nil)
}
app.run()
'''
with tempfile.TemporaryDirectory(prefix="oneboard-scroll-async-") as directory:
    path = Path(directory) / "main.swift"
    path.write_text(source)
    result = subprocess.run(["swift", str(path)], text=True, capture_output=True, timeout=45)
    print(result.stdout, end="")
    print(result.stderr, end="")
    raise SystemExit(0 if result.returncode == 0 and "ASYNC PASS" in result.stdout else 1)
