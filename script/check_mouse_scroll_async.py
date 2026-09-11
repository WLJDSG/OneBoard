#!/usr/bin/env python3
"""Exercise delayed cross-process target validation without posting desktop input."""
from pathlib import Path
from mouse_scroll_fixture import runtime_stubs
import subprocess
import os
import tempfile

root = Path(__file__).resolve().parent.parent
folder = Path(os.environ.get("ONEBOARD_SCROLL_SOURCE", root / "OneBoard/Modules/MouseScrolling"))
source = "\n".join((folder / name).read_text() for name in ["MouseScrollConfiguration.swift", "MouseScrollService.swift"])
source = source.replace("let app = AXUIElementCreateApplication(pid)", "if true { precondition(!Thread.isMainThread); Thread.sleep(forTimeInterval: 0.04); return .remote(AXUIElementCreateApplication(point.x < 1000 ? 1 : 2)) }; let app = AXUIElementCreateApplication(pid)")
if "func windowStack()" in source:
    source = source.replace("nonisolated private static func windowStack() -> [WindowGeometry] {", "nonisolated private static func windowStack() -> [WindowGeometry] { if true { return [WindowGeometry(id: 42, bounds: CGRect(x: 0, y: 0, width: 2000, height: 1000))] }")
else:
    source = source.replace("guard let list = CGWindowListCopyWindowInfo", "if true { return 42 }; guard let list = CGWindowListCopyWindowInfo")
source = source.replace("CGEvent(source: nil)?.location", "Optional(fixtureReadPointer())")
source = source.replace("event.post(tap: .cgSessionEventTap)", "fixtureReceive(event, from: self)")
source = source.replace("guard case let .remote(element) = region else { return nil }", "if true { if case let .remote(element) = region { return CGRect(x: CFEqual(element, AXUIElementCreateApplication(1)) ? 0 : 1000, y: 0, width: 1000, height: 1000) }; return nil }; guard case let .remote(element) = region else { return nil }")
source = source.replace("NSRunningApplication(processIdentifier: targetPID)?.isTerminated == false", "true")
source = source.replace("AXIsProcessTrusted()", "true")
source = source.replace("CGEventSource.counterForEventType(.combinedSessionState, eventType: type)", "fixtureClickCount")
source += runtime_stubs()
source += r'''
@MainActor var fixturePointer = CGPoint(x:500,y:300)
@MainActor var fixtureDelivered = 0
@MainActor var fixtureClickCount: UInt32 = 0
@MainActor var fixtureSimulateMovement = false
@MainActor var fixtureHoldFrames = false
@MainActor var fixtureQueuedFrames: [CGEvent] = []
@MainActor func fixtureReceive(_ event: CGEvent, from service: MouseScrollService) {
 if fixtureHoldFrames { fixtureQueuedFrames.append(event.copy()!); return }
 if let accepted = service.fixtureDispatch(event) {
  fixtureDelivered += Int(accepted.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
 }
}
@MainActor func fixtureReleaseFrames(_ service: MouseScrollService) {
 fixtureHoldFrames = false
 let frames = fixtureQueuedFrames
 fixtureQueuedFrames.removeAll()
 for frame in frames { fixtureReceive(frame, from: service) }
}
@MainActor func fixtureReadPointer() -> CGPoint {
 let point = fixturePointer
 if fixtureSimulateMovement { fixturePointer.x += 0.01 }
 return point
}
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
 func fixtureDispatch(_ event: CGEvent) -> CGEvent? {
  let result = handle(type:.scrollWheel,event:event)?.takeUnretainedValue()
  return result
 }
 func fixtureFinishFrame() {
  advanceFrame(at: ProcessInfo.processInfo.systemUptime + 3) { x, y in post(x: x, y: y) }
 }
 func fixtureFirstFrame() {
  precondition(regionLookup != nil && !regionReady, "Must exercise a pending AX query")
  advanceFrame(at: ProcessInfo.processInfo.systemUptime + 1.0 / 60.0) { x, y in post(x: x, y: y) }
 }
 func fixtureInput() {
  let event = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:3,wheel2:0,wheel3:0)!
  event.flags = []
  event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: 0)
  event.location = fixturePointer
  let pid: pid_t = 42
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
 if ProcessInfo.processInfo.environment["ONEBOARD_SCROLL_CASE"] == "queued" {
  service.prepareFixture()
  fixtureHoldFrames = true
  service.fixtureInput()
  service.fixtureFirstFrame()
  precondition(!fixtureQueuedFrames.isEmpty)
  fixtureClickCount += 1
  fixtureReleaseFrames(service)
  precondition(fixtureDelivered == 0, "Already posted frames survived a click")
  service.stop()
  fixturePointer.x = 500
  fixtureHoldFrames = true
  service.prepareFixture()
  service.fixtureInput()
  service.fixtureFirstFrame()
  fixturePointer.x = 530
  fixtureReleaseFrames(service)
  try? await Task.sleep(for:.milliseconds(700))
  precondition(fixtureDelivered == 30, "First queued frame lost distance while region was unresolved")
  service.stop()
  fixtureDelivered = 0
  fixtureHoldFrames = true
  service.prepareFixture()
  service.fixtureInput()
  service.fixtureFinishFrame()
  service.fixtureTick()
  fixtureReleaseFrames(service)
  precondition(fixtureDelivered == 30, "Natural completion must still deliver its last queued frame")
  service.stop()
  fixtureDelivered = 0
  fixtureHoldFrames = true
  service.prepareFixture()
  service.fixtureInput()
  service.fixtureFirstFrame()
  fixturePointer.x = 1500
  fixtureReleaseFrames(service)
  precondition(fixtureDelivered == 0, "Queued frames followed the cursor into another pane")
  service.stop()
  fixturePointer.x = 500
  fixtureHoldFrames = true
  service.prepareFixture()
  service.fixtureInput()
  service.fixtureFirstFrame()
  fixturePointer.x = 1500
  service.fixtureInput()
  try? await Task.sleep(for:.milliseconds(700))
  fixtureReleaseFrames(service)
  precondition(fixtureDelivered == 30, "Old queued session mixed into new pane: \(fixtureDelivered)")
  service.stop()
  print("ASYNC PASS: queued click/crossing/session frames rejected, natural last frame preserved")
  app.terminate(nil); return
 }
 if ProcessInfo.processInfo.environment["ONEBOARD_SCROLL_CASE"] == "click" {
  service.prepareFixture()
  service.fixtureInput()
  try? await Task.sleep(for:.milliseconds(70))
  let beforeClick = fixtureDelivered
  fixtureClickCount += 1
  for _ in 0..<20 {
   service.fixtureTick()
   try? await Task.sleep(for:.milliseconds(8))
  }
  precondition(fixtureDelivered == beforeClick, "Click revived or continued old tail: \(beforeClick) -> \(fixtureDelivered)")
  print("ASYNC PASS: click cancels old tail")
  service.stop(); app.terminate(nil); return
 }
 if ProcessInfo.processInfo.environment["ONEBOARD_SCROLL_CASE"] == "motion" {
  service.prepareFixture()
  service.fixtureInput()
  try? await Task.sleep(for:.milliseconds(70))
  let beforeMove = fixtureDelivered
  fixtureSimulateMovement = true
  for _ in 0..<60 {
   service.fixtureInput()
   service.fixtureTick()
   try? await Task.sleep(for:.milliseconds(8))
  }
  precondition(fixtureDelivered - beforeMove > 1200, "Continuously moving pointer starved frames: \(fixtureDelivered - beforeMove)")
  fixtureSimulateMovement = false
  print("ASYNC PASS: moving pointer kept delivering", fixtureDelivered - beforeMove)
  service.stop(); app.terminate(nil); return
 }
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
  fixturePointer.x = 500 + Double(index % 2) * 30
  service.fixtureInput()
  try? await Task.sleep(for:.milliseconds(8))
  service.fixtureTick()
 }
 let during = fixtureDelivered
 precondition(during >= 2600, "Sustained input must respond during rolling, not after release: \(during)")
 for _ in 0..<70 {
  try? await Task.sleep(for:.milliseconds(10))
  service.fixtureTick()
 }
 precondition(fixtureDelivered == 3600, "Moving-pointer distance lost or still queued: \(fixtureDelivered)")
 service.stop()
 print("SUSTAINED during",during,"total",fixtureDelivered)
 fixtureDelivered = 0
 fixturePointer.x = 500
 service.prepareFixture()
 service.fixtureInput()
 try? await Task.sleep(for:.milliseconds(70))
 for index in 0..<20 {
  fixturePointer.x = 500 + Double(index) * 10
  try? await Task.sleep(for:.milliseconds(8))
  service.fixtureTick()
 }
 try? await Task.sleep(for:.milliseconds(450))
 precondition(fixtureDelivered == 30, "Moving inside a resolved list must finish its tail")
 service.stop()
 fixtureDelivered = 0
 fixturePointer.x = 999
 service.prepareFixture()
 service.fixtureInput()
 try? await Task.sleep(for:.milliseconds(70))
 let beforeCrossing = fixtureDelivered
 fixturePointer.x = 1001
 for _ in 0..<20 {
  service.fixtureTick()
  try? await Task.sleep(for:.milliseconds(8))
 }
 precondition(fixtureDelivered == beforeCrossing, "Two-point crossing leaked old tail into adjacent list")
 service.fixtureInput()
 try? await Task.sleep(for:.milliseconds(700))
 precondition(fixtureDelivered == beforeCrossing + 30, "New list must receive only its own input")
 service.stop()
 print("BOUNDARY PASS: moving tail completed; 2-point crossing delivered no old tail")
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
