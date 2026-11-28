import AppKit
import ApplicationServices

guard CommandLine.arguments.count == 3,
      let pid = Int32(CommandLine.arguments[1]),
      NSRunningApplication(processIdentifier: pid)?.executableURL?.path == CommandLine.arguments[2],
      AXIsProcessTrusted() else { exit(2) }

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementSetMessagingTimeout(element, 0.5)
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func buttons(_ element: AXUIElement) -> [AXUIElement] {
    let own = (attribute(element, "AXRole") as? String == "AXButton") ? [element] : []
    return own + (attribute(element, "AXChildren") as? [AXUIElement] ?? []).flatMap { buttons($0) }
}

let root = AXUIElementCreateApplication(pid)
var window: AXUIElement?
let deadline = Date().addingTimeInterval(3)
while window == nil, Date() < deadline {
    window = (attribute(root, "AXWindows") as? [AXUIElement] ?? []).first {
        attribute($0, "AXTitle") as? String == "OneBoard navigation AX regression"
    }
    if window == nil { Thread.sleep(forTimeInterval: 0.05) }
}
guard let window else { exit(3) }

func assertSelection(_ expected: String, _ phase: String) {
    let navigation = buttons(window).filter {
        ["JWT", "JSON"].contains(attribute($0, "AXDescription") as? String ?? "")
    }
    let selected = navigation.filter { attribute($0, "AXSelected") as? Bool == true }
    guard navigation.count == 2, selected.count == 1,
          attribute(selected[0], "AXDescription") as? String == expected else {
        fputs("FAIL: \(phase) expected only \(expected) selected\n", stderr)
        exit(4)
    }
    print("PASS: \(phase), only \(expected) selected")
}

assertSelection("JSON", "initial")
for title in ["JWT", "JSON"] {
    guard let button = buttons(window).first(where: { attribute($0, "AXDescription") as? String == title }),
          AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else { exit(5) }
    Thread.sleep(forTimeInterval: 0.15)
    assertSelection(title, "switch")
}
print("PASS: 3 native navigation selection checks")
