import AppKit
import OneBoardCore
import Carbon.HIToolbox

/// 保存 macOS 虚拟键码，键帽文字仅用于展示，不参与匹配。
struct PhysicalHoldKey {
    private static let prefix = "physicalKeyCode:"
    let code: UInt16
    var id: String { Self.prefix + String(code) }

    init?(_ code: UInt16) {
        guard code != kVK_Escape else { return nil }
        self.code = code
    }

    init?(id: String) {
        guard id.hasPrefix(Self.prefix), let code = UInt16(id.dropFirst(Self.prefix.count)) else { return nil }
        self.init(code)
    }

    var modifier: NSEvent.ModifierFlags {
        switch Int(code) {
        case kVK_Command, kVK_RightCommand: return .command
        case kVK_Option, kVK_RightOption: return .option
        case kVK_Shift, kVK_RightShift: return .shift
        case kVK_Control, kVK_RightControl: return .control
        case kVK_Function: return .function
        case kVK_CapsLock: return .capsLock
        default: return []
        }
    }

    static func pressed(in event: NSEvent) -> Self? {
        switch event.type {
        case .keyDown: return event.isARepeat ? nil : Self(event.keyCode)
        case .flagsChanged:
            guard let key = Self(event.keyCode), !key.modifier.isEmpty,
                  key.modifier == .capsLock || event.modifierFlags.contains(key.modifier) else { return nil }
            return key
        default: return nil
        }
    }

    // 按 Mac 键码排列的物理键帽，空位及扩展键保留编号。
    private static let labels = [
        "A", "S", "D", "F", "H", "G", "Z", "X", "C", "V", "§", "B", "Q", "W", "E", "R", // 0x00
        "Y", "T", "1", "2", "3", "4", "6", "5", "=", "9", "7", "-", "8", "0", "]", "O", // 0x10
        "U", "[", "I", "P", "Return", "L", "J", "'", "K", ";", "\\", ",", "/", "N", "M", ".", // 0x20
        "Tab", "Space", "· / `", "⌫", "", "", "⌘", "⌘", "⇧", "Caps Lock", "⌥", "⌃", "⇧", "⌥", "⌃", "Fn", // 0x30
        "F17", "Num .", "", "Num ×", "", "Num +", "", "Clear", "Vol +", "Vol −", "Mute", "Num ÷", "Num Enter", "", "Num −", "F18", // 0x40
        "F19", "Num =", "Num 0", "Num 1", "Num 2", "Num 3", "Num 4", "Num 5", "Num 6", "Num 7", "F20", "Num 8", "Num 9", "¥", "_", "Num ,", // 0x50
        "F5", "F6", "F7", "F3", "F8", "F9", "英数", "F11", "かな", "F13", "F16", "F14", "", "F10", "Menu", "F12", // 0x60
        "", "F15", "Help", "Home", "Page Up", "⌦", "F4", "End", "F2", "Page Down", "F1", "←", "→", "↓", "↑" // 0x70
    ]

    var label: String {
        let index = Int(code)
        guard Self.labels.indices.contains(index), !Self.labels[index].isEmpty else { return "Key \(code)" }
        let symbol = Self.labels[index]
        switch index {
        case kVK_Command, kVK_Option, kVK_Control, kVK_Shift:
            return L10n.format("左 %@", symbol)
        case kVK_RightCommand, kVK_RightOption, kVK_RightControl, kVK_RightShift:
            return L10n.format("右 %@", symbol)
        default: return symbol
        }
    }
}
