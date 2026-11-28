import AppKit
import SwiftUI

/// 使用应用级外观，让原生菜单、弹层及后续新窗口一起继承。
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    static let storageKey = "appAppearance"
    var id: String { rawValue }
    var title: String {
        switch self { case .system: return L10n.tr("跟随系统"); case .light: return L10n.tr("浅色"); case .dark: return L10n.tr("深色") }
    }
    var appearance: NSAppearance? {
        switch self { case .system: return nil; case .light: return NSAppearance(named: .aqua); case .dark: return NSAppearance(named: .darkAqua) }
    }
    var effectiveIsDark: Bool {
        switch self {
        case .light: return false
        case .dark: return true
        case .system:
            let style = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String
            return style?.caseInsensitiveCompare("Dark") == .orderedSame
        }
    }
    @MainActor static func applySaved() {
        NSApp.appearance = (Self(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system).appearance
    }
}
