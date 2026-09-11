#!/usr/bin/env python3
"""Inject slow AX replies into production source; wheel interception must not wait."""
from pathlib import Path
from mouse_scroll_fixture import runtime_stubs
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
folder = Path(os.environ.get("ONEBOARD_SCROLL_SOURCE", root / "OneBoard/Modules/MouseScrolling"))
source = "\n".join((folder / name).read_text() for name in ["MouseScrollConfiguration.swift", "MouseScrollService.swift"])
# The same injection applies before and after the async fix. No event is posted.
source = source.replace("let app = AXUIElementCreateApplication(pid)", "Thread.sleep(forTimeInterval: 0.08); let app = AXUIElementCreateApplication(pid)")
source += runtime_stubs()
source += r'''
extension Notification.Name {
 static let permissionFlowCompleted = Notification.Name("fixturePermission")
 static let systemCapabilityStatusDidChange = Notification.Name("fixtureCapability")
}
extension MouseScrollService {
 func measureInput() -> Double {
  configuration = MouseScrollConfiguration()
  configuration.enabled = true
  permissionCheckedAt = ProcessInfo.processInfo.systemUptime
  let event = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:3,wheel2:0,wheel3:0)!
  event.setIntegerValueField(.eventTargetUnixProcessID,value:1)
  event.setIntegerValueField(.mouseEventWindowUnderMousePointer,value:1)
  let start = ProcessInfo.processInfo.systemUptime
  let response = handle(type:.scrollWheel,event:event)?.takeUnretainedValue()
  let intercepted = response == nil || response?.getIntegerValueField(.eventSourceUserData) == Self.eventMarker
  let elapsed = ProcessInfo.processInfo.systemUptime - start
  stop()
  precondition(intercepted, "Fixture must exercise smooth interception")
  return elapsed
 }
}
let app = NSApplication.shared
let elapsed = MainActor.assumeIsolated { MouseScrollService.shared.measureInput() }
print("CALLBACK milliseconds", elapsed * 1000)
print(elapsed < 0.04 ? "NONBLOCKING PASS" : "NONBLOCKING FAIL")
'''
with tempfile.TemporaryDirectory(prefix="oneboard-scroll-nonblocking-") as directory:
    path = Path(directory) / "main.swift"
    path.write_text(source)
    result = subprocess.run(["swift", str(path)], text=True, capture_output=True, timeout=45)
    print(result.stdout, end="")
    print(result.stderr, end="")
    raise SystemExit(0 if result.returncode == 0 and "NONBLOCKING PASS" in result.stdout else 1)
