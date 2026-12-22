import AppKit
import Foundation
import OneBoardCore
import SwiftUI

/// 界面密度：控制设置页分区间距、行内边距与控件高度。
public enum OneBoardInterfaceDensity: String, Codable, CaseIterable, Identifiable, Sendable {
    case compact
    case standard
    case comfortable

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .compact: return L10n.tr("紧凑")
        case .standard: return L10n.tr("标准")
        case .comfortable: return L10n.tr("舒展")
        }
    }

    public var sectionSpacing: CGFloat {
        switch self {
        case .compact: return 16
        case .standard: return 24
        case .comfortable: return 30
        }
    }

    public var rowVerticalPadding: CGFloat {
        switch self {
        case .compact: return 10
        case .standard: return 14
        case .comfortable: return 18
        }
    }

    public var pageInset: CGFloat {
        switch self {
        case .compact: return 22
        case .standard: return 28
        case .comfortable: return 32
        }
    }

    public var panelInset: CGFloat {
        switch self {
        case .compact: return 12
        case .standard: return 16
        case .comfortable: return 20
        }
    }

    public var controlHeight: CGFloat {
        switch self {
        case .compact: return 27
        case .standard: return 30
        case .comfortable: return 34
        }
    }
}

/// 圆角风格：控制面板、卡片与控件圆角。
public enum OneBoardCornerStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case sharp
    case standard
    case rounded

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .sharp: return L10n.tr("利落")
        case .standard: return L10n.tr("默认")
        case .rounded: return L10n.tr("圆润")
        }
    }

    public var panelRadius: CGFloat {
        switch self {
        case .sharp: return 10
        case .standard: return 16
        case .rounded: return 20
        }
    }

    public var cardRadius: CGFloat {
        switch self {
        case .sharp: return 8
        case .standard: return 12
        case .rounded: return 16
        }
    }

    public var controlRadius: CGFloat {
        switch self {
        case .sharp: return 5
        case .standard: return 8
        case .rounded: return 11
        }
    }
}

/// 窗口背景材质（v1 兼容保留）。
public enum OneBoardSurfaceMaterial: String, Codable, CaseIterable, Identifiable, Sendable {
    case solid
    case translucent

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .solid: return L10n.tr("纯色中性")
        case .translucent: return L10n.tr("磨砂半透")
        }
    }
}

/// 侧栏图标风格（v1 兼容保留）。
public enum OneBoardSidebarIconStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case colorfulBadge
    case monochrome

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .colorfulBadge: return L10n.tr("彩色徽章")
        case .monochrome: return L10n.tr("单色图标")
        }
    }
}

/// 卡片视觉风格。
public enum OneBoardCardStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case bordered
    case flat
    case elevated
    case glass

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .bordered: return L10n.tr("细边框")
        case .flat: return L10n.tr("扁平")
        case .elevated: return L10n.tr("轻阴影")
        case .glass: return L10n.tr("磨砂玻璃")
        }
    }
}

/// 按钮视觉风格。
public enum OneBoardButtonStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case filled
    case soft
    case outlined
    case pill

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .filled: return L10n.tr("实心")
        case .soft: return L10n.tr("柔色")
        case .outlined: return L10n.tr("描边")
        case .pill: return L10n.tr("胶囊")
        }
    }
}

/// 按钮圆角形状。
public enum OneBoardButtonShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case sharp
    case rounded
    case soft
    case pill

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .sharp: return L10n.tr("利落")
        case .rounded: return L10n.tr("圆角")
        case .soft: return L10n.tr("大圆角")
        case .pill: return L10n.tr("胶囊")
        }
    }

    public var cornerRadius: CGFloat {
        switch self {
        case .sharp: return 4
        case .rounded: return 8
        case .soft: return 12
        case .pill: return 999
        }
    }
}

/// 按钮尺寸规格。
public enum OneBoardButtonSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small
    case medium
    case large

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .small: return L10n.tr("小")
        case .medium: return L10n.tr("中")
        case .large: return L10n.tr("大")
        }
    }

    public var minHeight: CGFloat {
        switch self {
        case .small: return 26
        case .medium: return 30
        case .large: return 34
        }
    }

    public var fontSize: CGFloat {
        switch self {
        case .small: return 11
        case .medium: return 12
        case .large: return 13
        }
    }

    public var horizontalPadding: CGFloat {
        switch self {
        case .small: return 10
        case .medium: return 12
        case .large: return 15
        }
    }
}

/// 图标底托形态。
public enum OneBoardIconShape: String, Codable, CaseIterable, Identifiable, Sendable {
    case roundedSquare
    case circle
    case plainGlyph

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .roundedSquare: return L10n.tr("圆角矩形")
        case .circle: return L10n.tr("圆形")
        case .plainGlyph: return L10n.tr("无底纯图标")
        }
    }
}

/// 图标着色模式。
public enum OneBoardIconTintMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case multiColor
    case themeAccent
    case monochrome

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .multiColor: return L10n.tr("多色默认")
        case .themeAccent: return L10n.tr("跟随强调色")
        case .monochrome: return L10n.tr("单色中性")
        }
    }
}

/// 设置窗口侧边栏位置。
public enum OneBoardSidebarPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case left
    case right
    case top

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .left: return L10n.tr("左侧")
        case .right: return L10n.tr("右侧")
        case .top: return L10n.tr("顶部")
        }
    }
}

/// 设置页内容区卡片排版方式。
public enum OneBoardContentLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case singleColumn
    case twoColumn

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .singleColumn: return L10n.tr("单列")
        case .twoColumn: return L10n.tr("双列网格")
        }
    }
}

/// 侧栏选中条风格。
public enum OneBoardSidebarActiveStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case softPill
    case accentSolid
    case leftBar
    case glow

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .softPill: return L10n.tr("柔底胶囊")
        case .accentSolid: return L10n.tr("实心高亮")
        case .leftBar: return L10n.tr("左侧彩条")
        case .glow: return L10n.tr("发光描边")
        }
    }
}

/// 窗口角落装饰贴图挂件位置。
public enum OneBoardMascotPlacement: String, Codable, CaseIterable, Identifiable, Sendable {
    case bottomRight
    case bottomLeft
    case topRight
    case sidebarBottom

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .bottomRight: return L10n.tr("右下角")
        case .bottomLeft: return L10n.tr("左下角")
        case .topRight: return L10n.tr("右上角")
        case .sidebarBottom: return L10n.tr("侧栏底部")
        }
    }
}

/// 全局界面字体风格。
public enum OneBoardFontDesign: String, Codable, CaseIterable, Identifiable, Sendable {
    case `default`
    case rounded
    case monospaced
    case serif

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .default: return L10n.tr("系统默认")
        case .rounded: return L10n.tr("圆润")
        case .monospaced: return L10n.tr("等宽")
        case .serif: return L10n.tr("衬线")
        }
    }

    public var swiftUIDesign: Font.Design {
        switch self {
        case .default: return .default
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        case .serif: return .serif
        }
    }
}

/// 侧栏独立外观令牌（支持蓝底白字、独立渐变、模糊与选中条风格）。
public struct OneBoardSidebarThemeTokens: Codable, Hashable, Sendable {
    public var useIndependentStyle: Bool
    public var lightBackgroundHex: String?
    public var darkBackgroundHex: String?
    public var lightGradientEndHex: String?
    public var darkGradientEndHex: String?
    public var opacity: Double
    public var blur: Double
    public var lightTextHex: String?
    public var darkTextHex: String?
    public var activeItemStyle: OneBoardSidebarActiveStyle
    public var lightActiveAccentHex: String?
    public var darkActiveAccentHex: String?

    public init(
        useIndependentStyle: Bool = false,
        lightBackgroundHex: String? = nil,
        darkBackgroundHex: String? = nil,
        lightGradientEndHex: String? = nil,
        darkGradientEndHex: String? = nil,
        opacity: Double = 1.0,
        blur: Double = 0.0,
        lightTextHex: String? = nil,
        darkTextHex: String? = nil,
        activeItemStyle: OneBoardSidebarActiveStyle = .softPill,
        lightActiveAccentHex: String? = nil,
        darkActiveAccentHex: String? = nil
    ) {
        self.useIndependentStyle = useIndependentStyle
        self.lightBackgroundHex = lightBackgroundHex
        self.darkBackgroundHex = darkBackgroundHex
        self.lightGradientEndHex = lightGradientEndHex
        self.darkGradientEndHex = darkGradientEndHex
        self.opacity = min(1.0, max(0.2, opacity))
        self.blur = min(24.0, max(0.0, blur))
        self.lightTextHex = lightTextHex
        self.darkTextHex = darkTextHex
        self.activeItemStyle = activeItemStyle
        self.lightActiveAccentHex = lightActiveAccentHex
        self.darkActiveAccentHex = darkActiveAccentHex
    }

    private enum CodingKeys: String, CodingKey {
        case useIndependentStyle
        case lightBackgroundHex, darkBackgroundHex
        case lightGradientEndHex, darkGradientEndHex
        case opacity, blur
        case lightTextHex, darkTextHex
        case activeItemStyle
        case lightActiveAccentHex, darkActiveAccentHex
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.useIndependentStyle = (try? c.decodeIfPresent(Bool.self, forKey: .useIndependentStyle)) ?? false
        self.lightBackgroundHex = try c.decodeIfPresent(String.self, forKey: .lightBackgroundHex)
        self.darkBackgroundHex = try c.decodeIfPresent(String.self, forKey: .darkBackgroundHex)
        self.lightGradientEndHex = try c.decodeIfPresent(String.self, forKey: .lightGradientEndHex)
        self.darkGradientEndHex = try c.decodeIfPresent(String.self, forKey: .darkGradientEndHex)
        let rawOpacity = (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? 1.0
        self.opacity = min(1.0, max(0.2, rawOpacity))
        let rawBlur = (try? c.decodeIfPresent(Double.self, forKey: .blur)) ?? 0.0
        self.blur = min(24.0, max(0.0, rawBlur))
        self.lightTextHex = try c.decodeIfPresent(String.self, forKey: .lightTextHex)
        self.darkTextHex = try c.decodeIfPresent(String.self, forKey: .darkTextHex)
        self.activeItemStyle = (try? c.decodeIfPresent(OneBoardSidebarActiveStyle.self, forKey: .activeItemStyle)) ?? .softPill
        self.lightActiveAccentHex = try c.decodeIfPresent(String.self, forKey: .lightActiveAccentHex)
        self.darkActiveAccentHex = try c.decodeIfPresent(String.self, forKey: .darkActiveAccentHex)
    }
}

/// 窗口背景类型。
public enum OneBoardBackgroundKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case solid
    case gradient
    case translucent
    case wallpaper

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .solid: return L10n.tr("纯色")
        case .gradient: return L10n.tr("双色渐变")
        case .translucent: return L10n.tr("系统磨砂")
        case .wallpaper: return L10n.tr("本地壁纸")
        }
    }
}

/// 窗口背景配置（纯色 / 渐变 / 系统磨砂 / 本地壁纸）。
public struct OneBoardBackgroundConfig: Codable, Hashable, Sendable {
    public var kind: OneBoardBackgroundKind
    public var lightGradientStartHex: String?
    public var lightGradientEndHex: String?
    public var darkGradientStartHex: String?
    public var darkGradientEndHex: String?
    public var gradientAngle: Double
    public var wallpaperRelativePath: String?
    public var wallpaperBlur: Double
    public var wallpaperDimOpacity: Double
    public var mascotRelativePath: String?
    public var mascotPlacement: OneBoardMascotPlacement
    public var mascotSize: Double
    public var mascotOpacity: Double
    public var mascotOffsetX: Double
    public var mascotOffsetY: Double

    public init(
        kind: OneBoardBackgroundKind = .solid,
        lightGradientStartHex: String? = "#EBF2FA",
        lightGradientEndHex: String? = "#F5EEFA",
        darkGradientStartHex: String? = "#1A222E",
        darkGradientEndHex: String? = "#221D2E",
        gradientAngle: Double = 135,
        wallpaperRelativePath: String? = nil,
        wallpaperBlur: Double = 16,
        wallpaperDimOpacity: Double = 0.22,
        mascotRelativePath: String? = nil,
        mascotPlacement: OneBoardMascotPlacement = .bottomRight,
        mascotSize: Double = 140,
        mascotOpacity: Double = 0.92,
        mascotOffsetX: Double = 12,
        mascotOffsetY: Double = 12
    ) {
        self.kind = kind
        self.lightGradientStartHex = lightGradientStartHex
        self.lightGradientEndHex = lightGradientEndHex
        self.darkGradientStartHex = darkGradientStartHex
        self.darkGradientEndHex = darkGradientEndHex
        self.gradientAngle = gradientAngle
        self.wallpaperRelativePath = wallpaperRelativePath
        self.wallpaperBlur = wallpaperBlur
        self.wallpaperDimOpacity = wallpaperDimOpacity
        self.mascotRelativePath = mascotRelativePath
        self.mascotPlacement = mascotPlacement
        self.mascotSize = min(280, max(60, mascotSize))
        self.mascotOpacity = min(1.0, max(0.1, mascotOpacity))
        self.mascotOffsetX = mascotOffsetX
        self.mascotOffsetY = mascotOffsetY
    }

    private enum CodingKeys: String, CodingKey {
        case kind, lightGradientStartHex, lightGradientEndHex, darkGradientStartHex, darkGradientEndHex
        case gradientAngle, wallpaperRelativePath, wallpaperBlur, wallpaperDimOpacity
        case mascotRelativePath, mascotPlacement, mascotSize, mascotOpacity, mascotOffsetX, mascotOffsetY
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = (try? c.decodeIfPresent(OneBoardBackgroundKind.self, forKey: .kind)) ?? .solid
        self.lightGradientStartHex = try c.decodeIfPresent(String.self, forKey: .lightGradientStartHex)
        self.lightGradientEndHex = try c.decodeIfPresent(String.self, forKey: .lightGradientEndHex)
        self.darkGradientStartHex = try c.decodeIfPresent(String.self, forKey: .darkGradientStartHex)
        self.darkGradientEndHex = try c.decodeIfPresent(String.self, forKey: .darkGradientEndHex)
        self.gradientAngle = (try? c.decodeIfPresent(Double.self, forKey: .gradientAngle)) ?? 135
        self.wallpaperRelativePath = try c.decodeIfPresent(String.self, forKey: .wallpaperRelativePath)
        self.wallpaperBlur = (try? c.decodeIfPresent(Double.self, forKey: .wallpaperBlur)) ?? 16
        self.wallpaperDimOpacity = (try? c.decodeIfPresent(Double.self, forKey: .wallpaperDimOpacity)) ?? 0.22
        self.mascotRelativePath = try c.decodeIfPresent(String.self, forKey: .mascotRelativePath)
        self.mascotPlacement = (try? c.decodeIfPresent(OneBoardMascotPlacement.self, forKey: .mascotPlacement)) ?? .bottomRight
        let rawSize = (try? c.decodeIfPresent(Double.self, forKey: .mascotSize)) ?? 140
        self.mascotSize = min(280, max(60, rawSize))
        let rawMascotOpacity = (try? c.decodeIfPresent(Double.self, forKey: .mascotOpacity)) ?? 0.92
        self.mascotOpacity = min(1.0, max(0.1, rawMascotOpacity))
        self.mascotOffsetX = (try? c.decodeIfPresent(Double.self, forKey: .mascotOffsetX)) ?? 12
        self.mascotOffsetY = (try? c.decodeIfPresent(Double.self, forKey: .mascotOffsetY)) ?? 12
    }
}

/// 窗口布局令牌（侧栏位置、宽度与内容区列数）。
public struct OneBoardLayoutTokens: Codable, Hashable, Sendable {
    public var sidebarPosition: OneBoardSidebarPosition
    public var sidebarWidth: Double
    public var contentLayout: OneBoardContentLayout

    public init(
        sidebarPosition: OneBoardSidebarPosition = .left,
        sidebarWidth: Double = 214,
        contentLayout: OneBoardContentLayout = .singleColumn
    ) {
        self.sidebarPosition = sidebarPosition
        self.sidebarWidth = min(280, max(180, sidebarWidth))
        self.contentLayout = contentLayout
    }

    private enum CodingKeys: String, CodingKey {
        case sidebarPosition, sidebarWidth, contentLayout
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sidebarPosition = (try? c.decodeIfPresent(OneBoardSidebarPosition.self, forKey: .sidebarPosition)) ?? .left
        let rawWidth = (try? c.decodeIfPresent(Double.self, forKey: .sidebarWidth)) ?? 214
        self.sidebarWidth = min(280, max(180, rawWidth))
        self.contentLayout = (try? c.decodeIfPresent(OneBoardContentLayout.self, forKey: .contentLayout)) ?? .singleColumn
    }
}

/// 自定义图标描述（SF Symbol / Emoji / 本地图片）。
public struct OneBoardCustomIconSpec: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case sfSymbol
        case emoji
        case image
    }

    public var kind: Kind
    public var value: String
    public var colorHex: String?

    public init(kind: Kind, value: String, colorHex: String? = nil) {
        self.kind = kind
        self.value = value
        self.colorHex = colorHex
    }
}

/// 浅色或深色模式下的色板令牌（十六进制色值）。
public struct OneBoardThemePaletteTokens: Codable, Hashable, Sendable {
    public var accent: String
    public var onAccent: String
    public var canvas: String
    public var surface: String
    public var border: String
    public var hover: String
    public var textPrimary: String?
    public var textSecondary: String?
    public var success: String?
    public var warning: String?
    public var destructive: String?

    public init(
        accent: String,
        onAccent: String,
        canvas: String,
        surface: String,
        border: String,
        hover: String,
        textPrimary: String? = nil,
        textSecondary: String? = nil,
        success: String? = nil,
        warning: String? = nil,
        destructive: String? = nil
    ) {
        self.accent = accent
        self.onAccent = onAccent
        self.canvas = canvas
        self.surface = surface
        self.border = border
        self.hover = hover
        self.textPrimary = textPrimary
        self.textSecondary = textSecondary
        self.success = success
        self.warning = warning
        self.destructive = destructive
    }
}

/// 主题默认样式令牌。
public struct OneBoardThemeStyleTokens: Codable, Hashable, Sendable {
    public var density: OneBoardInterfaceDensity
    public var cornerStyle: OneBoardCornerStyle
    public var surfaceMaterial: OneBoardSurfaceMaterial
    public var sidebarIconStyle: OneBoardSidebarIconStyle
    public var cardStyle: OneBoardCardStyle
    public var buttonStyle: OneBoardButtonStyle
    public var iconShape: OneBoardIconShape
    public var iconTintMode: OneBoardIconTintMode
    public var cardBorderWidth: Double
    public var cardTopAccentHex: String?
    public var cardCornerBadge: String?
    public var cardOpacity: Double
    public var cardBlur: Double
    public var buttonShape: OneBoardButtonShape
    public var buttonSize: OneBoardButtonSize
    public var cardCornerRadius: Double?
    public var cardShadowOpacity: Double
    public var cardShadowRadius: Double
    public var cardShadowHex: String?
    public var cardPaddingScale: Double
    public var fontDesign: OneBoardFontDesign
    public var fontScale: Double
    public var toggleAccentHex: String?
    public var cardDividerOpacity: Double
    public var cardSpacingScale: Double
    public var secondaryButtonBgHex: String?
    public var secondaryButtonBorderHex: String?
    public var segmentedAccentHex: String?
    public var inputBgHex: String?
    public var inputFocusBorderHex: String?
    public var pageTitleScale: Double
    public var sectionHeaderScale: Double
    public var captionScale: Double
    public var headingWeightBold: Bool

    public init(
        density: OneBoardInterfaceDensity = .standard,
        cornerStyle: OneBoardCornerStyle = .standard,
        surfaceMaterial: OneBoardSurfaceMaterial = .solid,
        sidebarIconStyle: OneBoardSidebarIconStyle = .colorfulBadge,
        cardStyle: OneBoardCardStyle = .bordered,
        buttonStyle: OneBoardButtonStyle = .filled,
        iconShape: OneBoardIconShape = .roundedSquare,
        iconTintMode: OneBoardIconTintMode = .multiColor,
        cardBorderWidth: Double = 1.0,
        cardTopAccentHex: String? = nil,
        cardCornerBadge: String? = nil,
        cardOpacity: Double = 1.0,
        cardBlur: Double = 0.0,
        buttonShape: OneBoardButtonShape = .rounded,
        buttonSize: OneBoardButtonSize = .medium,
        cardCornerRadius: Double? = nil,
        cardShadowOpacity: Double = 0.08,
        cardShadowRadius: Double = 12,
        cardShadowHex: String? = nil,
        cardPaddingScale: Double = 1.0,
        fontDesign: OneBoardFontDesign = .default,
        fontScale: Double = 1.0,
        toggleAccentHex: String? = nil,
        cardDividerOpacity: Double = 0.45,
        cardSpacingScale: Double = 1.0,
        secondaryButtonBgHex: String? = nil,
        secondaryButtonBorderHex: String? = nil,
        segmentedAccentHex: String? = nil,
        inputBgHex: String? = nil,
        inputFocusBorderHex: String? = nil,
        pageTitleScale: Double = 1.0,
        sectionHeaderScale: Double = 1.0,
        captionScale: Double = 1.0,
        headingWeightBold: Bool = false
    ) {
        self.density = density
        self.cornerStyle = cornerStyle
        self.surfaceMaterial = surfaceMaterial
        self.sidebarIconStyle = sidebarIconStyle
        self.cardStyle = cardStyle
        self.buttonStyle = buttonStyle
        self.iconShape = iconShape
        self.iconTintMode = iconTintMode
        self.cardBorderWidth = min(3.0, max(0.0, cardBorderWidth))
        let trimmedAccent = cardTopAccentHex?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.cardTopAccentHex = trimmedAccent.isEmpty ? nil : trimmedAccent
        let trimmedBadge = cardCornerBadge?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.cardCornerBadge = trimmedBadge.isEmpty ? nil : trimmedBadge
        self.cardOpacity = min(1.0, max(0.2, cardOpacity))
        self.cardBlur = min(24.0, max(0.0, cardBlur))
        self.buttonShape = buttonShape
        self.buttonSize = buttonSize
        self.cardCornerRadius = cardCornerRadius.map { min(28.0, max(0.0, $0)) }
        self.cardShadowOpacity = min(0.45, max(0.0, cardShadowOpacity))
        self.cardShadowRadius = min(28.0, max(0.0, cardShadowRadius))
        let trimmedShadowHex = cardShadowHex?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.cardShadowHex = trimmedShadowHex.isEmpty ? nil : trimmedShadowHex
        self.cardPaddingScale = min(1.35, max(0.75, cardPaddingScale))
        self.fontDesign = fontDesign
        self.fontScale = min(1.15, max(0.90, fontScale))
        let trimmedToggle = toggleAccentHex?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.toggleAccentHex = trimmedToggle.isEmpty ? nil : trimmedToggle
        self.cardDividerOpacity = min(1.0, max(0.0, cardDividerOpacity))
        self.cardSpacingScale = min(1.5, max(0.6, cardSpacingScale))
        self.secondaryButtonBgHex = Self.normalizedOptionalHex(secondaryButtonBgHex)
        self.secondaryButtonBorderHex = Self.normalizedOptionalHex(secondaryButtonBorderHex)
        self.segmentedAccentHex = Self.normalizedOptionalHex(segmentedAccentHex)
        self.inputBgHex = Self.normalizedOptionalHex(inputBgHex)
        self.inputFocusBorderHex = Self.normalizedOptionalHex(inputFocusBorderHex)
        self.pageTitleScale = min(1.30, max(0.85, pageTitleScale))
        self.sectionHeaderScale = min(1.30, max(0.85, sectionHeaderScale))
        self.captionScale = min(1.25, max(0.85, captionScale))
        self.headingWeightBold = headingWeightBold
    }

    private static func normalizedOptionalHex(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case density, cornerStyle, surfaceMaterial, sidebarIconStyle
        case cardStyle, buttonStyle, iconShape, iconTintMode
        case cardBorderWidth, cardTopAccentHex, cardCornerBadge
        case cardOpacity, cardBlur, buttonShape, buttonSize
        case cardCornerRadius, cardShadowOpacity, cardShadowRadius, cardShadowHex, cardPaddingScale
        case fontDesign, fontScale, toggleAccentHex
        case cardDividerOpacity, cardSpacingScale
        case secondaryButtonBgHex, secondaryButtonBorderHex, segmentedAccentHex
        case inputBgHex, inputFocusBorderHex
        case pageTitleScale, sectionHeaderScale, captionScale, headingWeightBold
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.density = (try? c.decodeIfPresent(OneBoardInterfaceDensity.self, forKey: .density)) ?? .standard
        self.cornerStyle = (try? c.decodeIfPresent(OneBoardCornerStyle.self, forKey: .cornerStyle)) ?? .standard
        self.surfaceMaterial = (try? c.decodeIfPresent(OneBoardSurfaceMaterial.self, forKey: .surfaceMaterial)) ?? .solid
        let legacyIcon = (try? c.decodeIfPresent(OneBoardSidebarIconStyle.self, forKey: .sidebarIconStyle)) ?? .colorfulBadge
        self.sidebarIconStyle = legacyIcon
        self.cardStyle = (try? c.decodeIfPresent(OneBoardCardStyle.self, forKey: .cardStyle)) ?? .bordered
        let decodedButtonStyle = (try? c.decodeIfPresent(OneBoardButtonStyle.self, forKey: .buttonStyle)) ?? .filled
        self.buttonStyle = decodedButtonStyle
        self.iconShape = (try? c.decodeIfPresent(OneBoardIconShape.self, forKey: .iconShape)) ?? .roundedSquare
        if let tint = try? c.decodeIfPresent(OneBoardIconTintMode.self, forKey: .iconTintMode) {
            self.iconTintMode = tint
        } else {
            self.iconTintMode = legacyIcon == .monochrome ? .monochrome : .multiColor
        }
        let rawBorderWidth = (try? c.decodeIfPresent(Double.self, forKey: .cardBorderWidth)) ?? 1.0
        self.cardBorderWidth = min(3.0, max(0.0, rawBorderWidth))
        let decodedAccent = (try? c.decodeIfPresent(String.self, forKey: .cardTopAccentHex))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.cardTopAccentHex = decodedAccent.isEmpty ? nil : decodedAccent
        let decodedBadge = (try? c.decodeIfPresent(String.self, forKey: .cardCornerBadge))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.cardCornerBadge = decodedBadge.isEmpty ? nil : decodedBadge
        let rawOpacity = (try? c.decodeIfPresent(Double.self, forKey: .cardOpacity)) ?? 1.0
        self.cardOpacity = min(1.0, max(0.2, rawOpacity))
        let rawBlur = (try? c.decodeIfPresent(Double.self, forKey: .cardBlur)) ?? 0.0
        self.cardBlur = min(24.0, max(0.0, rawBlur))
        self.buttonShape = (try? c.decodeIfPresent(OneBoardButtonShape.self, forKey: .buttonShape))
            ?? (decodedButtonStyle == .pill ? .pill : .rounded)
        self.buttonSize = (try? c.decodeIfPresent(OneBoardButtonSize.self, forKey: .buttonSize)) ?? .medium
        self.cardCornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .cardCornerRadius)).map { min(28.0, max(0.0, $0)) }
        let rawShadowOp = (try? c.decodeIfPresent(Double.self, forKey: .cardShadowOpacity)) ?? 0.08
        self.cardShadowOpacity = min(0.45, max(0.0, rawShadowOp))
        let rawShadowRad = (try? c.decodeIfPresent(Double.self, forKey: .cardShadowRadius)) ?? 12.0
        self.cardShadowRadius = min(28.0, max(0.0, rawShadowRad))
        let decodedShadowHex = (try? c.decodeIfPresent(String.self, forKey: .cardShadowHex))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.cardShadowHex = decodedShadowHex.isEmpty ? nil : decodedShadowHex
        let rawPaddingScale = (try? c.decodeIfPresent(Double.self, forKey: .cardPaddingScale)) ?? 1.0
        self.cardPaddingScale = min(1.35, max(0.75, rawPaddingScale))
        self.fontDesign = (try? c.decodeIfPresent(OneBoardFontDesign.self, forKey: .fontDesign)) ?? .default
        let rawFontScale = (try? c.decodeIfPresent(Double.self, forKey: .fontScale)) ?? 1.0
        self.fontScale = min(1.15, max(0.90, rawFontScale))
        let decodedToggle = (try? c.decodeIfPresent(String.self, forKey: .toggleAccentHex))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.toggleAccentHex = decodedToggle.isEmpty ? nil : decodedToggle
        let rawDividerOpacity = (try? c.decodeIfPresent(Double.self, forKey: .cardDividerOpacity)) ?? 0.45
        self.cardDividerOpacity = min(1.0, max(0.0, rawDividerOpacity))
        let rawSpacingScale = (try? c.decodeIfPresent(Double.self, forKey: .cardSpacingScale)) ?? 1.0
        self.cardSpacingScale = min(1.5, max(0.6, rawSpacingScale))
        self.secondaryButtonBgHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .secondaryButtonBgHex))
        self.secondaryButtonBorderHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .secondaryButtonBorderHex))
        self.segmentedAccentHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .segmentedAccentHex))
        self.inputBgHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .inputBgHex))
        self.inputFocusBorderHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .inputFocusBorderHex))
        let rawPageTitleScale = (try? c.decodeIfPresent(Double.self, forKey: .pageTitleScale)) ?? 1.0
        self.pageTitleScale = min(1.30, max(0.85, rawPageTitleScale))
        let rawSectionHeaderScale = (try? c.decodeIfPresent(Double.self, forKey: .sectionHeaderScale)) ?? 1.0
        self.sectionHeaderScale = min(1.30, max(0.85, rawSectionHeaderScale))
        let rawCaptionScale = (try? c.decodeIfPresent(Double.self, forKey: .captionScale)) ?? 1.0
        self.captionScale = min(1.25, max(0.85, rawCaptionScale))
        self.headingWeightBold = (try? c.decodeIfPresent(Bool.self, forKey: .headingWeightBold)) ?? false
    }
}

/// 用户对当前主题样式的局部覆写项。
public struct OneBoardThemeStyleOverrides: Codable, Hashable, Sendable {
    public var density: OneBoardInterfaceDensity?
    public var cornerStyle: OneBoardCornerStyle?
    public var surfaceMaterial: OneBoardSurfaceMaterial?
    public var sidebarIconStyle: OneBoardSidebarIconStyle?
    public var cardStyle: OneBoardCardStyle?
    public var buttonStyle: OneBoardButtonStyle?
    public var iconShape: OneBoardIconShape?
    public var iconTintMode: OneBoardIconTintMode?
    public var sidebarPosition: OneBoardSidebarPosition?
    public var contentLayout: OneBoardContentLayout?
    public var cardBorderWidth: Double?
    public var cardTopAccentHex: String?
    public var cardCornerBadge: String?
    public var cardOpacity: Double?
    public var cardBlur: Double?
    public var buttonShape: OneBoardButtonShape?
    public var buttonSize: OneBoardButtonSize?

    public init(
        density: OneBoardInterfaceDensity? = nil,
        cornerStyle: OneBoardCornerStyle? = nil,
        surfaceMaterial: OneBoardSurfaceMaterial? = nil,
        sidebarIconStyle: OneBoardSidebarIconStyle? = nil,
        cardStyle: OneBoardCardStyle? = nil,
        buttonStyle: OneBoardButtonStyle? = nil,
        iconShape: OneBoardIconShape? = nil,
        iconTintMode: OneBoardIconTintMode? = nil,
        sidebarPosition: OneBoardSidebarPosition? = nil,
        contentLayout: OneBoardContentLayout? = nil,
        cardBorderWidth: Double? = nil,
        cardTopAccentHex: String? = nil,
        cardCornerBadge: String? = nil,
        cardOpacity: Double? = nil,
        cardBlur: Double? = nil,
        buttonShape: OneBoardButtonShape? = nil,
        buttonSize: OneBoardButtonSize? = nil
    ) {
        self.density = density
        self.cornerStyle = cornerStyle
        self.surfaceMaterial = surfaceMaterial
        self.sidebarIconStyle = sidebarIconStyle
        self.cardStyle = cardStyle
        self.buttonStyle = buttonStyle
        self.iconShape = iconShape
        self.iconTintMode = iconTintMode
        self.sidebarPosition = sidebarPosition
        self.contentLayout = contentLayout
        self.cardBorderWidth = cardBorderWidth
        self.cardTopAccentHex = cardTopAccentHex
        self.cardCornerBadge = cardCornerBadge
        self.cardOpacity = cardOpacity
        self.cardBlur = cardBlur
        self.buttonShape = buttonShape
        self.buttonSize = buttonSize
    }

    public var isEmpty: Bool {
        density == nil && cornerStyle == nil && surfaceMaterial == nil && sidebarIconStyle == nil
            && cardStyle == nil && buttonStyle == nil && iconShape == nil && iconTintMode == nil
            && sidebarPosition == nil && contentLayout == nil
            && cardBorderWidth == nil && cardTopAccentHex == nil && cardCornerBadge == nil
            && cardOpacity == nil && cardBlur == nil && buttonShape == nil && buttonSize == nil
    }

    public func applying(to base: OneBoardThemeStyleTokens) -> OneBoardThemeStyleTokens {
        let resolvedTint = iconTintMode ?? (sidebarIconStyle.map { $0 == .monochrome ? .monochrome : .multiColor } ?? base.iconTintMode)
        let resolvedLegacyIcon: OneBoardSidebarIconStyle = resolvedTint == .monochrome ? .monochrome : .colorfulBadge
        return OneBoardThemeStyleTokens(
            density: density ?? base.density,
            cornerStyle: cornerStyle ?? base.cornerStyle,
            surfaceMaterial: surfaceMaterial ?? base.surfaceMaterial,
            sidebarIconStyle: resolvedLegacyIcon,
            cardStyle: cardStyle ?? base.cardStyle,
            buttonStyle: buttonStyle ?? base.buttonStyle,
            iconShape: iconShape ?? base.iconShape,
            iconTintMode: resolvedTint,
            cardBorderWidth: cardBorderWidth ?? base.cardBorderWidth,
            cardTopAccentHex: cardTopAccentHex ?? base.cardTopAccentHex,
            cardCornerBadge: cardCornerBadge ?? base.cardCornerBadge,
            cardOpacity: cardOpacity ?? base.cardOpacity,
            cardBlur: cardBlur ?? base.cardBlur,
            buttonShape: buttonShape ?? base.buttonShape,
            buttonSize: buttonSize ?? base.buttonSize,
            cardCornerRadius: base.cardCornerRadius,
            cardShadowOpacity: base.cardShadowOpacity,
            cardShadowRadius: base.cardShadowRadius,
            cardShadowHex: base.cardShadowHex,
            cardPaddingScale: base.cardPaddingScale,
            fontDesign: base.fontDesign,
            fontScale: base.fontScale,
            toggleAccentHex: base.toggleAccentHex
        )
    }

    public func applying(to base: OneBoardLayoutTokens) -> OneBoardLayoutTokens {
        OneBoardLayoutTokens(
            sidebarPosition: sidebarPosition ?? base.sidebarPosition,
            sidebarWidth: base.sidebarWidth,
            contentLayout: contentLayout ?? base.contentLayout
        )
    }
}

/// 声明式主题包定义（对应 theme.json，v1/v2 前向兼容）。
public struct OneBoardThemeDefinition: Codable, Identifiable, Hashable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var author: String?
    public var summary: String?
    public var isBuiltin: Bool?
    public var light: OneBoardThemePaletteTokens
    public var dark: OneBoardThemePaletteTokens
    public var style: OneBoardThemeStyleTokens
    public var background: OneBoardBackgroundConfig
    public var layout: OneBoardLayoutTokens
    public var sidebar: OneBoardSidebarThemeTokens
    public var customIcons: [String: OneBoardCustomIconSpec]

    public init(
        schemaVersion: Int = OneBoardThemeDefinition.currentSchemaVersion,
        id: String,
        name: String,
        author: String? = nil,
        summary: String? = nil,
        isBuiltin: Bool? = nil,
        light: OneBoardThemePaletteTokens,
        dark: OneBoardThemePaletteTokens,
        style: OneBoardThemeStyleTokens = OneBoardThemeStyleTokens(),
        background: OneBoardBackgroundConfig = OneBoardBackgroundConfig(),
        layout: OneBoardLayoutTokens = OneBoardLayoutTokens(),
        sidebar: OneBoardSidebarThemeTokens = OneBoardSidebarThemeTokens(),
        customIcons: [String: OneBoardCustomIconSpec] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.author = author
        self.summary = summary
        self.isBuiltin = isBuiltin
        self.light = light
        self.dark = dark
        self.style = style
        self.background = background
        self.layout = layout
        self.sidebar = sidebar
        self.customIcons = customIcons
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, author, summary, isBuiltin, light, dark, style
        case background, layout, sidebar, customIcons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = (try c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 1
        self.id = try c.decode(String.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.author = try c.decodeIfPresent(String.self, forKey: .author)
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary)
        self.isBuiltin = try c.decodeIfPresent(Bool.self, forKey: .isBuiltin)
        self.light = try c.decode(OneBoardThemePaletteTokens.self, forKey: .light)
        self.dark = try c.decode(OneBoardThemePaletteTokens.self, forKey: .dark)
        let decodedStyle = (try? c.decodeIfPresent(OneBoardThemeStyleTokens.self, forKey: .style)) ?? OneBoardThemeStyleTokens()
        self.style = decodedStyle
        if let decodedBg = try? c.decodeIfPresent(OneBoardBackgroundConfig.self, forKey: .background) {
            self.background = decodedBg
        } else {
            self.background = OneBoardBackgroundConfig(kind: decodedStyle.surfaceMaterial == .translucent ? .translucent : .solid)
        }
        self.layout = (try? c.decodeIfPresent(OneBoardLayoutTokens.self, forKey: .layout)) ?? OneBoardLayoutTokens()
        self.sidebar = (try? c.decodeIfPresent(OneBoardSidebarThemeTokens.self, forKey: .sidebar)) ?? OneBoardSidebarThemeTokens()
        self.customIcons = (try? c.decodeIfPresent([String: OneBoardCustomIconSpec].self, forKey: .customIcons)) ?? [:]
    }
}

/// 解析与格式化十六进制色值。
public enum OneBoardThemeColorParser {
    public static func nsColor(fromHex hex: String, fallback: NSColor) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard !cleaned.isEmpty else { return fallback }

        var rawValue: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&rawValue) else { return fallback }

        switch cleaned.count {
        case 6:
            let r = CGFloat((rawValue & 0xFF0000) >> 16) / 255.0
            let g = CGFloat((rawValue & 0x00FF00) >> 8) / 255.0
            let b = CGFloat(rawValue & 0x0000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        case 8:
            let r = CGFloat((rawValue & 0xFF000000) >> 24) / 255.0
            let g = CGFloat((rawValue & 0x00FF0000) >> 16) / 255.0
            let b = CGFloat((rawValue & 0x0000FF00) >> 8) / 255.0
            let a = CGFloat(rawValue & 0x000000FF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        default:
            return fallback
        }
    }

    public static func hexString(from color: NSColor, includeAlpha: Bool = false) -> String {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int((min(1, max(0, srgb.redComponent)) * 255).rounded())
        let g = Int((min(1, max(0, srgb.greenComponent)) * 255).rounded())
        let b = Int((min(1, max(0, srgb.blueComponent)) * 255).rounded())
        if includeAlpha {
            let a = Int((min(1, max(0, srgb.alphaComponent)) * 255).rounded())
            return String(format: "#%02X%02X%02X%02X", r, g, b, a)
        }
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

/// 根据单一主强调色自动派生对比度合规的浅/深色板与柔和渐变。
public enum OneBoardPaletteGenerator {
    public static func generate(fromAccentHex hex: String) -> (
        light: OneBoardThemePaletteTokens,
        dark: OneBoardThemePaletteTokens,
        background: OneBoardBackgroundConfig
    ) {
        let base = OneBoardThemeColorParser.nsColor(
            fromHex: hex,
            fallback: NSColor(srgbRed: 0.22, green: 0.36, blue: 0.88, alpha: 1)
        ).usingColorSpace(.sRGB) ?? NSColor(srgbRed: 0.22, green: 0.36, blue: 0.88, alpha: 1)

        var hue: CGFloat = 0
        var sat: CGFloat = 0
        var bri: CGFloat = 0
        var alpha: CGFloat = 1
        base.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        let lightAccent = NSColor(calibratedHue: hue, saturation: min(1, max(0.35, sat)), brightness: min(0.85, max(0.38, bri)), alpha: 1)
        let darkAccent = NSColor(calibratedHue: hue, saturation: min(0.82, max(0.30, sat * 0.85)), brightness: min(0.92, max(0.68, bri + 0.14)), alpha: 1)

        let lightOnAccent = relativeLuminance(lightAccent) > 0.48 ? "#111111" : "#FFFFFF"
        let darkOnAccent = relativeLuminance(darkAccent) > 0.48 ? "#111111" : "#FFFFFF"

        let lightCanvas = NSColor(calibratedHue: hue, saturation: min(0.10, sat * 0.12), brightness: 0.96, alpha: 1)
        let lightSurface = NSColor(calibratedHue: hue, saturation: min(0.04, sat * 0.05), brightness: 1.0, alpha: 1)
        let darkCanvas = NSColor(calibratedHue: hue, saturation: min(0.18, sat * 0.24), brightness: 0.13, alpha: 1)
        let darkSurface = NSColor(calibratedHue: hue, saturation: min(0.16, sat * 0.20), brightness: 0.18, alpha: 1)

        let gradLightStart = NSColor(calibratedHue: hue, saturation: min(0.14, sat * 0.18), brightness: 0.96, alpha: 1)
        let gradLightEnd = NSColor(calibratedHue: fmod(hue + 0.08, 1.0), saturation: min(0.14, sat * 0.18), brightness: 0.94, alpha: 1)
        let gradDarkStart = NSColor(calibratedHue: hue, saturation: min(0.24, sat * 0.30), brightness: 0.14, alpha: 1)
        let gradDarkEnd = NSColor(calibratedHue: fmod(hue + 0.08, 1.0), saturation: min(0.22, sat * 0.28), brightness: 0.17, alpha: 1)

        let lightPalette = OneBoardThemePaletteTokens(
            accent: OneBoardThemeColorParser.hexString(from: lightAccent),
            onAccent: lightOnAccent,
            canvas: OneBoardThemeColorParser.hexString(from: lightCanvas),
            surface: OneBoardThemeColorParser.hexString(from: lightSurface),
            border: "#00000017",
            hover: "#0000000E"
        )
        let darkPalette = OneBoardThemePaletteTokens(
            accent: OneBoardThemeColorParser.hexString(from: darkAccent),
            onAccent: darkOnAccent,
            canvas: OneBoardThemeColorParser.hexString(from: darkCanvas),
            surface: OneBoardThemeColorParser.hexString(from: darkSurface),
            border: "#FFFFFF17",
            hover: "#FFFFFF10"
        )
        let bg = OneBoardBackgroundConfig(
            kind: .solid,
            lightGradientStartHex: OneBoardThemeColorParser.hexString(from: gradLightStart),
            lightGradientEndHex: OneBoardThemeColorParser.hexString(from: gradLightEnd),
            darkGradientStartHex: OneBoardThemeColorParser.hexString(from: gradDarkStart),
            darkGradientEndHex: OneBoardThemeColorParser.hexString(from: gradDarkEnd)
        )
        return (lightPalette, darkPalette, bg)
    }

    private static func relativeLuminance(_ color: NSColor) -> CGFloat {
        let c = color.usingColorSpace(.sRGB) ?? color
        func linear(_ v: CGFloat) -> CGFloat {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }
}

/// 内置 4 套官方主题预设。
public enum OneBoardThemePresets {
    public static let defaultID = "oneboard.default"

    public static let defaultNeutral = OneBoardThemeDefinition(
        id: defaultID,
        name: "默认中性",
        author: "OneBoard",
        summary: "浅蓝与深青绿，克制通透",
        isBuiltin: true,
        light: OneBoardThemePaletteTokens(
            accent: "#385CE0",
            onAccent: "#FFFFFF",
            canvas: "#F5F5F5",
            surface: "#FFFFFF",
            border: "#00000017",
            hover: "#0000000E"
        ),
        dark: OneBoardThemePaletteTokens(
            accent: "#6EC2B0",
            onAccent: "#000000",
            canvas: "#242424",
            surface: "#2E2E2E",
            border: "#FFFFFF17",
            hover: "#FFFFFF0E"
        ),
        style: OneBoardThemeStyleTokens(
            density: .standard,
            cornerStyle: .standard,
            surfaceMaterial: .solid,
            sidebarIconStyle: .colorfulBadge
        )
    )

    public static let graphite = OneBoardThemeDefinition(
        id: "oneboard.graphite",
        name: "石墨极客",
        author: "OneBoard",
        summary: "高对比冷灰，信息紧凑锐利",
        isBuiltin: true,
        light: OneBoardThemePaletteTokens(
            accent: "#147AAD",
            onAccent: "#FFFFFF",
            canvas: "#F0F2F5",
            surface: "#FCFCFF",
            border: "#18202B1A",
            hover: "#18202B0D"
        ),
        dark: OneBoardThemePaletteTokens(
            accent: "#59C7EB",
            onAccent: "#08131A",
            canvas: "#191C21",
            surface: "#262930",
            border: "#FFFFFF1A",
            hover: "#FFFFFF12"
        ),
        style: OneBoardThemeStyleTokens(
            density: .compact,
            cornerStyle: .sharp,
            surfaceMaterial: .solid,
            sidebarIconStyle: .colorfulBadge
        )
    )

    public static let warmPaper = OneBoardThemeDefinition(
        id: "oneboard.warm-paper",
        name: "暖纸护眼",
        author: "OneBoard",
        summary: "柔和暖米纸感，长时间阅读舒适",
        isBuiltin: true,
        light: OneBoardThemePaletteTokens(
            accent: "#BD612E",
            onAccent: "#FFFFFF",
            canvas: "#F5F0E6",
            surface: "#FCF9F2",
            border: "#4A36231C",
            hover: "#4A36230F"
        ),
        dark: OneBoardThemePaletteTokens(
            accent: "#E3965C",
            onAccent: "#1F140B",
            canvas: "#26211F",
            surface: "#332E29",
            border: "#FFF5EB1A",
            hover: "#FFF5EB10"
        ),
        style: OneBoardThemeStyleTokens(
            density: .comfortable,
            cornerStyle: .standard,
            surfaceMaterial: .solid,
            sidebarIconStyle: .colorfulBadge
        )
    )

    public static let oceanGlass = OneBoardThemeDefinition(
        id: "oneboard.ocean-glass",
        name: "海洋磨砂",
        author: "OneBoard",
        summary: "半透毛玻璃基底，轻盈圆润",
        isBuiltin: true,
        light: OneBoardThemePaletteTokens(
            accent: "#1773D9",
            onAccent: "#FFFFFF",
            canvas: "#EBF2FA",
            surface: "#FFFFFFDB",
            border: "#143A661A",
            hover: "#143A660E"
        ),
        dark: OneBoardThemePaletteTokens(
            accent: "#61BFF2",
            onAccent: "#071826",
            canvas: "#1A2430",
            surface: "#243040",
            border: "#E6F2FF1C",
            hover: "#E6F2FF12"
        ),
        style: OneBoardThemeStyleTokens(
            density: .standard,
            cornerStyle: .rounded,
            surfaceMaterial: .translucent,
            sidebarIconStyle: .colorfulBadge,
            cardStyle: .glass
        ),
        background: OneBoardBackgroundConfig(kind: .translucent)
    )

    public static let all: [OneBoardThemeDefinition] = [
        defaultNeutral,
        graphite,
        warmPaper,
        oceanGlass,
    ]
}
