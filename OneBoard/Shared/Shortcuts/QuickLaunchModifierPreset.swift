import AppKit
import Carbon.HIToolbox
import Foundation

/// 速启全局快捷键触发修饰键预设；切换后整套字母/数字/功能键绑定同步生效，无需逐个重绑。
enum QuickLaunchModifierPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case option
    case controlOption
    case optionShift
    case commandOption

    static let storageKey = "quickLaunch.modifierPreset"

    var id: String { rawValue }

    /// 紧凑修饰键符号（用于键帽、菜单栏快捷键提示和分段选择器）
    var symbol: String {
        switch self {
        case .option: return "⌥"
        case .controlOption: return "⌃⌥"
        case .optionShift: return "⌥⇧"
        case .commandOption: return "⌘⌥"
        }
    }

    /// 面向提示文案的可读名称
    var displayName: String {
        switch self {
        case .option: return "Option"
        case .controlOption: return "Control + Option"
        case .optionShift: return "Option + Shift"
        case .commandOption: return "Command + Option"
        }
    }

    /// AppKit / KeyboardShortcuts 使用的修饰键标志
    var modifierFlags: NSEvent.ModifierFlags {
        switch self {
        case .option: return [.option]
        case .controlOption: return [.control, .option]
        case .optionShift: return [.option, .shift]
        case .commandOption: return [.command, .option]
        }
    }

    /// Carbon RegisterEventHotKey（独立截图进程）使用的修饰键掩码
    var carbonModifiers: UInt32 {
        switch self {
        case .option: return UInt32(optionKey)
        case .controlOption: return UInt32(controlKey | optionKey)
        case .optionShift: return UInt32(optionKey | shiftKey)
        case .commandOption: return UInt32(cmdKey | optionKey)
        }
    }

    static func current(defaults: UserDefaults = .standard) -> QuickLaunchModifierPreset {
        guard let raw = defaults.string(forKey: storageKey),
              let preset = QuickLaunchModifierPreset(rawValue: raw) else {
            return .option
        }
        return preset
    }

    static func setCurrent(_ preset: QuickLaunchModifierPreset, defaults: UserDefaults = .standard) {
        defaults.set(preset.rawValue, forKey: storageKey)
    }
}
