import SwiftUI
import AppKit

// MARK: - OneBoard 通用设计令牌

/// 兼容既有组件的语义入口，与设置及工具面板共用自适应颜色。
public enum OneBoardColors {

    // MARK: 自适应强调色

    public static let accent = SettingsPalette.accent
    public static let accentLight = accent.opacity(0.08)
    public static let accentMedium = accent.opacity(0.15)

    // MARK: 语义色

    public static let success = Color(nsColor: .systemGreen)
    public static let warning = Color(nsColor: .systemOrange)
    public static let destructive = Color(nsColor: .systemRed)

    // MARK: 自适应文本色

    public static let textPrimary = Color.primary
    public static let textSecondary = Color.secondary
    public static let textTertiary = Color.secondary

    // MARK: 背景色

    /// 面板底色
    public static let panelBg = SettingsPalette.canvas
    /// 搜索栏/Hover 背景
    public static let hoverBg = SettingsPalette.hover
    /// 选中行背景
    public static let selectedBg = accent.opacity(0.06)
    /// Header 底
    public static let headerBg = SettingsPalette.canvas

    // MARK: 边框

    /// 面板边框
    public static let panelBorder = SettingsPalette.border
    /// 分割线
    public static let divider = SettingsPalette.border
    /// Header 底线
    public static let headerBorder = divider
    /// 搜索栏背景
    public static let searchBg = SettingsPalette.surface

    // MARK: 内容区颜色

    public static let background = Color(nsColor: .controlBackgroundColor)
    public static let surface = hoverBg
    public static let border = divider
    public static let borderSubtle = Color.primary.opacity(0.05)
    public static let pinnedHighlight = accent.opacity(0.04)

    // MARK: NSColor

    public static let nsAccent = NSColor(SettingsPalette.accent)
    public static let nsAccentLight = nsAccent.withAlphaComponent(0.08)
    public static let nsAccentDark = nsAccent
}

// MARK: - 间距（8pt 网格）

public enum OneBoardSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 20
    public static let twoXL: CGFloat = 24
    public static let threeXL: CGFloat = 32
    public static let twoXS: CGFloat = 4
}

// MARK: - 紧凑内容圆角

public enum OneBoardRadius {
    public static let sm: CGFloat = 6
    public static let md: CGFloat = 8
    public static let lg: CGFloat = 10
    public static let xl: CGFloat = 10
    public static let twoXL: CGFloat = 14
    public static let pill: CGFloat = 8
}

// MARK: - 浮层阴影

public enum OneBoardShadow {
    public static let sm = (color: Color.black.opacity(0.04), radius: CGFloat(3), y: CGFloat(1))
    public static let md = (color: Color.black.opacity(0.05), radius: CGFloat(6), y: CGFloat(2))
    public static let lg = (color: Color.black.opacity(0.04), radius: CGFloat(12), y: CGFloat(4))
}

// MARK: - 字体

public enum OneBoardFont {
    public static let title = Font.system(size: 15, weight: .semibold)
    public static let headline = Font.system(size: 15, weight: .semibold)
    public static let body = Font.system(size: 14, weight: .regular)
    public static let callout = Font.system(size: 13, weight: .regular)
    public static let caption = Font.system(size: 11, weight: .regular)
    public static let captionSmall = Font.system(size: 11, weight: .regular)
    public static let mono = Font.system(size: 12, weight: .regular, design: .monospaced)
    public static let titleLarge = Font.system(size: 20, weight: .semibold)
    public static let monoBody = mono
    public static let monoCaption = Font.system(size: 11, weight: .regular, design: .monospaced)
}
