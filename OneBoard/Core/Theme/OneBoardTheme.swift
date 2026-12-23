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

/// 背景渐变模式。
public enum OneBoardGradientMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case linear
    case radial

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .linear: return L10n.tr("线性渐变")
        case .radial: return L10n.tr("径向渐变")
        }
    }
}

/// 壁纸填充模式。
public enum OneBoardWallpaperContentMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fill
    case fit
    case tile

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .fill: return L10n.tr("铺满裁剪")
        case .fit: return L10n.tr("完整适应")
        case .tile: return L10n.tr("平铺重复")
        }
    }
}

/// 背景叠加纹理类型。
public enum OneBoardBackgroundPattern: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case dots
    case grid
    case noise

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .none: return L10n.tr("无纹理")
        case .dots: return L10n.tr("细点阵")
        case .grid: return L10n.tr("细网格")
        case .noise: return L10n.tr("微噪点")
        }
    }
}

/// 正文字重选项。
public enum OneBoardFontWeightOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular
    case medium
    case semibold

    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .regular: return L10n.tr("常规")
        case .medium: return L10n.tr("中等")
        case .semibold: return L10n.tr("半粗")
        }
    }

    public var swiftUIWeight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        }
    }
}

/// 自由装饰贴纸/挂件图层（支持图片、Emoji、SF Symbol、文字标签）。
public struct OneBoardCanvasSticker: Codable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case image
        case emoji
        case sfSymbol
        case text

        public var id: String { rawValue }

        public var localizedTitle: String {
            switch self {
            case .image: return L10n.tr("图片")
            case .emoji: return "Emoji"
            case .sfSymbol: return L10n.tr("符号")
            case .text: return L10n.tr("文字")
            }
        }
    }

    public enum Layer: String, Codable, CaseIterable, Identifiable, Sendable {
        case behindContent
        case aboveContent

        public var id: String { rawValue }

        public var localizedTitle: String {
            switch self {
            case .behindContent: return L10n.tr("底层背景")
            case .aboveContent: return L10n.tr("前景透传")
            }
        }
    }

    public enum Anchor: String, Codable, CaseIterable, Identifiable, Sendable {
        case ratio
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight

        public var id: String { rawValue }
    }

    public var id: String
    public var name: String
    public var kind: Kind
    public var value: String
    public var xRatio: Double
    public var yRatio: Double
    public var width: Double
    public var rotation: Double
    public var opacity: Double
    public var flipHorizontal: Bool
    public var flipVertical: Bool
    public var colorHex: String?
    public var backgroundHex: String?
    public var cornerRadius: Double
    public var shadowRadius: Double
    public var layer: Layer
    public var isVisible: Bool
    public var isLocked: Bool
    public var anchor: Anchor?
    public var safeInset: Double?

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: Kind,
        value: String,
        xRatio: Double = 0.85,
        yRatio: Double = 0.82,
        width: Double = 120,
        rotation: Double = 0,
        opacity: Double = 0.95,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        colorHex: String? = nil,
        backgroundHex: String? = nil,
        cornerRadius: Double = 0,
        shadowRadius: Double = 0,
        layer: Layer = .aboveContent,
        isVisible: Bool = true,
        isLocked: Bool = false,
        anchor: Anchor? = nil,
        safeInset: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.value = value
        self.xRatio = min(1.0, max(0.0, xRatio))
        self.yRatio = min(1.0, max(0.0, yRatio))
        self.width = min(360.0, max(24.0, width))
        self.rotation = min(180.0, max(-180.0, rotation))
        self.opacity = min(1.0, max(0.05, opacity))
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
        self.colorHex = Self.normalizedOptionalHex(colorHex)
        self.backgroundHex = Self.normalizedOptionalHex(backgroundHex)
        self.cornerRadius = min(40.0, max(0.0, cornerRadius))
        self.shadowRadius = min(24.0, max(0.0, shadowRadius))
        self.layer = layer
        self.isVisible = isVisible
        self.isLocked = isLocked
        self.anchor = anchor
        self.safeInset = safeInset.map { min(200.0, max(0.0, $0)) }
    }

    private static func normalizedOptionalHex(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, value, xRatio, yRatio, width, rotation, opacity
        case flipHorizontal, flipVertical, colorHex, backgroundHex, cornerRadius, shadowRadius
        case layer, isVisible, isLocked, anchor, safeInset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? L10n.tr("贴纸")
        self.kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .emoji
        self.value = (try? c.decodeIfPresent(String.self, forKey: .value)) ?? "✨"
        self.xRatio = min(1.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .xRatio)) ?? 0.85))
        self.yRatio = min(1.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .yRatio)) ?? 0.82))
        self.width = min(360.0, max(24.0, (try? c.decodeIfPresent(Double.self, forKey: .width)) ?? 120))
        self.rotation = min(180.0, max(-180.0, (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? 0))
        self.opacity = min(1.0, max(0.05, (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? 0.95))
        self.flipHorizontal = (try? c.decodeIfPresent(Bool.self, forKey: .flipHorizontal)) ?? false
        self.flipVertical = (try? c.decodeIfPresent(Bool.self, forKey: .flipVertical)) ?? false
        self.colorHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .colorHex))
        self.backgroundHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .backgroundHex))
        self.cornerRadius = min(40.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .cornerRadius)) ?? 0))
        self.shadowRadius = min(24.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .shadowRadius)) ?? 0))
        self.layer = (try? c.decodeIfPresent(Layer.self, forKey: .layer)) ?? .aboveContent
        self.isVisible = (try? c.decodeIfPresent(Bool.self, forKey: .isVisible)) ?? true
        self.isLocked = (try? c.decodeIfPresent(Bool.self, forKey: .isLocked)) ?? false
        self.anchor = try? c.decodeIfPresent(Anchor.self, forKey: .anchor)
        self.safeInset = (try? c.decodeIfPresent(Double.self, forKey: .safeInset)).map { min(200.0, max(0.0, $0)) }
    }
}

/// 单个界面元素的局部样式覆写（通过 data-id 精准绑定）。
public struct OneBoardElementStyleOverride: Codable, Hashable, Sendable {
    public var backgroundHex: String?
    public var backgroundEndHex: String?
    public var opacity: Double?
    public var blur: Double?
    public var cornerRadius: Double?
    public var borderColorHex: String?
    public var borderWidth: Double?
    public var textColorHex: String?
    public var fontScale: Double?
    public var shadowOpacity: Double?
    public var shadowRadius: Double?
    public var shadowColorHex: String?
    public var paddingScale: Double?
    public var topAccentHex: String?
    public var cornerBadge: String?
    public var accentHex: String?
    public var darkBackgroundHex: String?
    public var darkBackgroundEndHex: String?
    public var darkBorderColorHex: String?
    public var darkTextColorHex: String?
    public var darkAccentHex: String?
    public var isHidden: Bool

    public init(
        backgroundHex: String? = nil,
        backgroundEndHex: String? = nil,
        opacity: Double? = nil,
        blur: Double? = nil,
        cornerRadius: Double? = nil,
        borderColorHex: String? = nil,
        borderWidth: Double? = nil,
        textColorHex: String? = nil,
        fontScale: Double? = nil,
        shadowOpacity: Double? = nil,
        shadowRadius: Double? = nil,
        shadowColorHex: String? = nil,
        paddingScale: Double? = nil,
        topAccentHex: String? = nil,
        cornerBadge: String? = nil,
        accentHex: String? = nil,
        darkBackgroundHex: String? = nil,
        darkBackgroundEndHex: String? = nil,
        darkBorderColorHex: String? = nil,
        darkTextColorHex: String? = nil,
        darkAccentHex: String? = nil,
        isHidden: Bool = false
    ) {
        self.backgroundHex = Self.normalizedOptional(backgroundHex)
        self.backgroundEndHex = Self.normalizedOptional(backgroundEndHex)
        self.opacity = opacity.map { min(1.0, max(0.1, $0)) }
        self.blur = blur.map { min(24.0, max(0.0, $0)) }
        self.cornerRadius = cornerRadius.map { min(32.0, max(0.0, $0)) }
        self.borderColorHex = Self.normalizedOptional(borderColorHex)
        self.borderWidth = borderWidth.map { min(3.0, max(0.0, $0)) }
        self.textColorHex = Self.normalizedOptional(textColorHex)
        self.fontScale = fontScale.map { min(1.5, max(0.75, $0)) }
        self.shadowOpacity = shadowOpacity.map { min(0.45, max(0.0, $0)) }
        self.shadowRadius = shadowRadius.map { min(28.0, max(0.0, $0)) }
        self.shadowColorHex = Self.normalizedOptional(shadowColorHex)
        self.paddingScale = paddingScale.map { min(1.6, max(0.6, $0)) }
        self.topAccentHex = Self.normalizedOptional(topAccentHex)
        self.cornerBadge = Self.normalizedOptional(cornerBadge)
        self.accentHex = Self.normalizedOptional(accentHex)
        self.darkBackgroundHex = Self.normalizedOptional(darkBackgroundHex)
        self.darkBackgroundEndHex = Self.normalizedOptional(darkBackgroundEndHex)
        self.darkBorderColorHex = Self.normalizedOptional(darkBorderColorHex)
        self.darkTextColorHex = Self.normalizedOptional(darkTextColorHex)
        self.darkAccentHex = Self.normalizedOptional(darkAccentHex)
        self.isHidden = isHidden
    }

    public var isEmpty: Bool {
        backgroundHex == nil && backgroundEndHex == nil && opacity == nil && blur == nil
            && cornerRadius == nil && borderColorHex == nil && borderWidth == nil
            && textColorHex == nil && fontScale == nil && shadowOpacity == nil
            && shadowRadius == nil && shadowColorHex == nil && paddingScale == nil
            && topAccentHex == nil && cornerBadge == nil && accentHex == nil
            && darkBackgroundHex == nil && darkBackgroundEndHex == nil
            && darkBorderColorHex == nil && darkTextColorHex == nil && darkAccentHex == nil
            && !isHidden
    }

    public var hasDarkOverrides: Bool {
        darkBackgroundHex != nil || darkBackgroundEndHex != nil
            || darkBorderColorHex != nil || darkTextColorHex != nil || darkAccentHex != nil
    }

    public func resolvedBackgroundHex(for colorScheme: ColorScheme) -> String? {
        colorScheme == .dark ? (darkBackgroundHex ?? backgroundHex) : backgroundHex
    }

    public func resolvedBackgroundEndHex(for colorScheme: ColorScheme) -> String? {
        colorScheme == .dark ? (darkBackgroundEndHex ?? backgroundEndHex) : backgroundEndHex
    }

    public func resolvedBorderColorHex(for colorScheme: ColorScheme) -> String? {
        colorScheme == .dark ? (darkBorderColorHex ?? borderColorHex) : borderColorHex
    }

    public func resolvedTextColorHex(for colorScheme: ColorScheme) -> String? {
        colorScheme == .dark ? (darkTextColorHex ?? textColorHex) : textColorHex
    }

    public func resolvedAccentHex(for colorScheme: ColorScheme) -> String? {
        colorScheme == .dark ? (darkAccentHex ?? accentHex) : accentHex
    }

    public func resolved(forDark isDark: Bool) -> OneBoardElementStyleOverride {
        guard isDark, hasDarkOverrides else { return self }
        return OneBoardElementStyleOverride(
            backgroundHex: darkBackgroundHex ?? backgroundHex,
            backgroundEndHex: darkBackgroundEndHex ?? backgroundEndHex,
            opacity: opacity,
            blur: blur,
            cornerRadius: cornerRadius,
            borderColorHex: darkBorderColorHex ?? borderColorHex,
            borderWidth: borderWidth,
            textColorHex: darkTextColorHex ?? textColorHex,
            fontScale: fontScale,
            shadowOpacity: shadowOpacity,
            shadowRadius: shadowRadius,
            shadowColorHex: shadowColorHex,
            paddingScale: paddingScale,
            topAccentHex: topAccentHex,
            cornerBadge: cornerBadge,
            accentHex: darkAccentHex ?? accentHex,
            darkBackgroundHex: darkBackgroundHex,
            darkBackgroundEndHex: darkBackgroundEndHex,
            darkBorderColorHex: darkBorderColorHex,
            darkTextColorHex: darkTextColorHex,
            darkAccentHex: darkAccentHex,
            isHidden: isHidden
        )
    }

    public var propertyCount: Int {
        var count = 0
        if backgroundHex != nil { count += 1 }
        if backgroundEndHex != nil { count += 1 }
        if opacity != nil { count += 1 }
        if blur != nil { count += 1 }
        if cornerRadius != nil { count += 1 }
        if borderColorHex != nil { count += 1 }
        if borderWidth != nil { count += 1 }
        if textColorHex != nil { count += 1 }
        if fontScale != nil { count += 1 }
        if shadowOpacity != nil { count += 1 }
        if shadowRadius != nil { count += 1 }
        if shadowColorHex != nil { count += 1 }
        if paddingScale != nil { count += 1 }
        if topAccentHex != nil { count += 1 }
        if cornerBadge != nil { count += 1 }
        if accentHex != nil { count += 1 }
        if darkBackgroundHex != nil { count += 1 }
        if darkBackgroundEndHex != nil { count += 1 }
        if darkBorderColorHex != nil { count += 1 }
        if darkTextColorHex != nil { count += 1 }
        if darkAccentHex != nil { count += 1 }
        if isHidden { count += 1 }
        return count
    }

    public func merged(over base: OneBoardElementStyleOverride?) -> OneBoardElementStyleOverride {
        guard let base else { return self }
        return OneBoardElementStyleOverride(
            backgroundHex: backgroundHex ?? base.backgroundHex,
            backgroundEndHex: backgroundEndHex ?? base.backgroundEndHex,
            opacity: opacity ?? base.opacity,
            blur: blur ?? base.blur,
            cornerRadius: cornerRadius ?? base.cornerRadius,
            borderColorHex: borderColorHex ?? base.borderColorHex,
            borderWidth: borderWidth ?? base.borderWidth,
            textColorHex: textColorHex ?? base.textColorHex,
            fontScale: fontScale ?? base.fontScale,
            shadowOpacity: shadowOpacity ?? base.shadowOpacity,
            shadowRadius: shadowRadius ?? base.shadowRadius,
            shadowColorHex: shadowColorHex ?? base.shadowColorHex,
            paddingScale: paddingScale ?? base.paddingScale,
            topAccentHex: topAccentHex ?? base.topAccentHex,
            cornerBadge: cornerBadge ?? base.cornerBadge,
            accentHex: accentHex ?? base.accentHex,
            darkBackgroundHex: darkBackgroundHex ?? base.darkBackgroundHex,
            darkBackgroundEndHex: darkBackgroundEndHex ?? base.darkBackgroundEndHex,
            darkBorderColorHex: darkBorderColorHex ?? base.darkBorderColorHex,
            darkTextColorHex: darkTextColorHex ?? base.darkTextColorHex,
            darkAccentHex: darkAccentHex ?? base.darkAccentHex,
            isHidden: isHidden || base.isHidden
        )
    }

    private static func normalizedOptional(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case backgroundHex, backgroundEndHex, opacity, blur, cornerRadius
        case borderColorHex, borderWidth, textColorHex, fontScale
        case shadowOpacity, shadowRadius, shadowColorHex, paddingScale
        case topAccentHex, cornerBadge, accentHex
        case darkBackgroundHex, darkBackgroundEndHex, darkBorderColorHex, darkTextColorHex, darkAccentHex
        case isHidden
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.backgroundHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .backgroundHex))
        self.backgroundEndHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .backgroundEndHex))
        self.opacity = (try? c.decodeIfPresent(Double.self, forKey: .opacity)).map { min(1.0, max(0.1, $0)) }
        self.blur = (try? c.decodeIfPresent(Double.self, forKey: .blur)).map { min(24.0, max(0.0, $0)) }
        self.cornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .cornerRadius)).map { min(32.0, max(0.0, $0)) }
        self.borderColorHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .borderColorHex))
        self.borderWidth = (try? c.decodeIfPresent(Double.self, forKey: .borderWidth)).map { min(3.0, max(0.0, $0)) }
        self.textColorHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .textColorHex))
        self.fontScale = (try? c.decodeIfPresent(Double.self, forKey: .fontScale)).map { min(1.5, max(0.75, $0)) }
        self.shadowOpacity = (try? c.decodeIfPresent(Double.self, forKey: .shadowOpacity)).map { min(0.45, max(0.0, $0)) }
        self.shadowRadius = (try? c.decodeIfPresent(Double.self, forKey: .shadowRadius)).map { min(28.0, max(0.0, $0)) }
        self.shadowColorHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .shadowColorHex))
        self.paddingScale = (try? c.decodeIfPresent(Double.self, forKey: .paddingScale)).map { min(1.6, max(0.6, $0)) }
        self.topAccentHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .topAccentHex))
        self.cornerBadge = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .cornerBadge))
        self.accentHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .accentHex))
        self.darkBackgroundHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .darkBackgroundHex))
        self.darkBackgroundEndHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .darkBackgroundEndHex))
        self.darkBorderColorHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .darkBorderColorHex))
        self.darkTextColorHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .darkTextColorHex))
        self.darkAccentHex = Self.normalizedOptional(try? c.decodeIfPresent(String.self, forKey: .darkAccentHex))
        self.isHidden = (try? c.decodeIfPresent(Bool.self, forKey: .isHidden)) ?? false
    }
}

/// 可跨页、跨组件复用的命名样式类（类似 CSS Class / Figma Style）。
public struct OneBoardThemeStyleClass: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var override: OneBoardElementStyleOverride

    public init(id: String, name: String, override: OneBoardElementStyleOverride = OneBoardElementStyleOverride()) {
        self.id = id
        self.name = name
        self.override = override
    }
}

/// 侧栏独立外观令牌（支持蓝底白字、独立渐变、模糊、圆角边距、导航项与品牌精调）。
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
    public var cornerRadius: Double?
    public var outerMargin: Double
    public var innerPadding: Double
    public var borderWidth: Double
    public var lightBorderHex: String?
    public var darkBorderHex: String?
    public var shadowOpacity: Double
    public var shadowRadius: Double
    public var itemCornerRadius: Double
    public var itemVerticalPadding: Double
    public var itemSpacing: Double
    public var itemIconSize: Double
    public var itemFontSize: Double
    public var brandTitle: String?
    public var showBrandHeader: Bool
    public var brandIconSize: Double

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
        darkActiveAccentHex: String? = nil,
        cornerRadius: Double? = nil,
        outerMargin: Double = 16.0,
        innerPadding: Double = 14.0,
        borderWidth: Double = 1.0,
        lightBorderHex: String? = nil,
        darkBorderHex: String? = nil,
        shadowOpacity: Double = 0.18,
        shadowRadius: Double = 14.0,
        itemCornerRadius: Double = 12.0,
        itemVerticalPadding: Double = 8.0,
        itemSpacing: Double = 2.0,
        itemIconSize: Double = 22.0,
        itemFontSize: Double = 13.0,
        brandTitle: String? = nil,
        showBrandHeader: Bool = true,
        brandIconSize: Double = 42.0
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
        self.cornerRadius = cornerRadius.map { min(28.0, max(0.0, $0)) }
        self.outerMargin = min(28.0, max(0.0, outerMargin))
        self.innerPadding = min(24.0, max(6.0, innerPadding))
        self.borderWidth = min(2.5, max(0.0, borderWidth))
        let trimmedLightBorder = lightBorderHex?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.lightBorderHex = trimmedLightBorder.isEmpty ? nil : trimmedLightBorder
        let trimmedDarkBorder = darkBorderHex?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.darkBorderHex = trimmedDarkBorder.isEmpty ? nil : trimmedDarkBorder
        self.shadowOpacity = min(0.45, max(0.0, shadowOpacity))
        self.shadowRadius = min(28.0, max(0.0, shadowRadius))
        self.itemCornerRadius = min(20.0, max(4.0, itemCornerRadius))
        self.itemVerticalPadding = min(14.0, max(4.0, itemVerticalPadding))
        self.itemSpacing = min(12.0, max(0.0, itemSpacing))
        self.itemIconSize = min(28.0, max(16.0, itemIconSize))
        self.itemFontSize = min(16.0, max(11.0, itemFontSize))
        let trimmedTitle = brandTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.brandTitle = trimmedTitle.isEmpty ? nil : trimmedTitle
        self.showBrandHeader = showBrandHeader
        self.brandIconSize = min(56.0, max(28.0, brandIconSize))
    }

    private enum CodingKeys: String, CodingKey {
        case useIndependentStyle
        case lightBackgroundHex, darkBackgroundHex
        case lightGradientEndHex, darkGradientEndHex
        case opacity, blur
        case lightTextHex, darkTextHex
        case activeItemStyle
        case lightActiveAccentHex, darkActiveAccentHex
        case cornerRadius, outerMargin, innerPadding, borderWidth
        case lightBorderHex, darkBorderHex, shadowOpacity, shadowRadius
        case itemCornerRadius, itemVerticalPadding, itemSpacing, itemIconSize, itemFontSize
        case brandTitle, showBrandHeader, brandIconSize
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
        self.cornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .cornerRadius)).map { min(28.0, max(0.0, $0)) }
        self.outerMargin = min(28.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .outerMargin)) ?? 16.0))
        self.innerPadding = min(24.0, max(6.0, (try? c.decodeIfPresent(Double.self, forKey: .innerPadding)) ?? 14.0))
        self.borderWidth = min(2.5, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .borderWidth)) ?? 1.0))
        let decodedLightBorder = (try? c.decodeIfPresent(String.self, forKey: .lightBorderHex))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.lightBorderHex = decodedLightBorder.isEmpty ? nil : decodedLightBorder
        let decodedDarkBorder = (try? c.decodeIfPresent(String.self, forKey: .darkBorderHex))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.darkBorderHex = decodedDarkBorder.isEmpty ? nil : decodedDarkBorder
        self.shadowOpacity = min(0.45, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .shadowOpacity)) ?? 0.18))
        self.shadowRadius = min(28.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .shadowRadius)) ?? 14.0))
        self.itemCornerRadius = min(20.0, max(4.0, (try? c.decodeIfPresent(Double.self, forKey: .itemCornerRadius)) ?? 12.0))
        self.itemVerticalPadding = min(14.0, max(4.0, (try? c.decodeIfPresent(Double.self, forKey: .itemVerticalPadding)) ?? 8.0))
        self.itemSpacing = min(12.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .itemSpacing)) ?? 2.0))
        self.itemIconSize = min(28.0, max(16.0, (try? c.decodeIfPresent(Double.self, forKey: .itemIconSize)) ?? 22.0))
        self.itemFontSize = min(16.0, max(11.0, (try? c.decodeIfPresent(Double.self, forKey: .itemFontSize)) ?? 13.0))
        let decodedTitle = (try? c.decodeIfPresent(String.self, forKey: .brandTitle))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.brandTitle = decodedTitle.isEmpty ? nil : decodedTitle
        self.showBrandHeader = (try? c.decodeIfPresent(Bool.self, forKey: .showBrandHeader)) ?? true
        self.brandIconSize = min(56.0, max(28.0, (try? c.decodeIfPresent(Double.self, forKey: .brandIconSize)) ?? 42.0))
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

/// 窗口背景配置（纯色 / 多色线性或径向渐变 / 系统磨砂 / 浅深独立壁纸 / 纹理叠加）。
public struct OneBoardBackgroundConfig: Codable, Hashable, Sendable {
    public var kind: OneBoardBackgroundKind
    public var gradientMode: OneBoardGradientMode
    public var lightGradientStartHex: String?
    public var lightGradientMidHex: String?
    public var lightGradientExtraHex: String?
    public var lightGradientEndHex: String?
    public var darkGradientStartHex: String?
    public var darkGradientMidHex: String?
    public var darkGradientExtraHex: String?
    public var darkGradientEndHex: String?
    public var gradientAngle: Double
    public var wallpaperRelativePath: String?
    public var darkWallpaperRelativePath: String?
    public var wallpaperContentMode: OneBoardWallpaperContentMode
    public var wallpaperScale: Double
    public var wallpaperOffsetX: Double
    public var wallpaperOffsetY: Double
    public var wallpaperBrightness: Double
    public var wallpaperSaturation: Double
    public var wallpaperBlur: Double
    public var wallpaperDimOpacity: Double
    public var patternKind: OneBoardBackgroundPattern
    public var patternOpacity: Double
    public var patternSpacing: Double
    public var patternColorHex: String?
    public var mascotRelativePath: String?
    public var mascotPlacement: OneBoardMascotPlacement
    public var mascotSize: Double
    public var mascotOpacity: Double
    public var mascotOffsetX: Double
    public var mascotOffsetY: Double

    public init(
        kind: OneBoardBackgroundKind = .solid,
        gradientMode: OneBoardGradientMode = .linear,
        lightGradientStartHex: String? = "#EBF2FA",
        lightGradientMidHex: String? = nil,
        lightGradientExtraHex: String? = nil,
        lightGradientEndHex: String? = "#F5EEFA",
        darkGradientStartHex: String? = "#1A222E",
        darkGradientMidHex: String? = nil,
        darkGradientExtraHex: String? = nil,
        darkGradientEndHex: String? = "#221D2E",
        gradientAngle: Double = 135,
        wallpaperRelativePath: String? = nil,
        darkWallpaperRelativePath: String? = nil,
        wallpaperContentMode: OneBoardWallpaperContentMode = .fill,
        wallpaperScale: Double = 1.0,
        wallpaperOffsetX: Double = 0.0,
        wallpaperOffsetY: Double = 0.0,
        wallpaperBrightness: Double = 0.0,
        wallpaperSaturation: Double = 1.0,
        wallpaperBlur: Double = 16,
        wallpaperDimOpacity: Double = 0.22,
        patternKind: OneBoardBackgroundPattern = .none,
        patternOpacity: Double = 0.08,
        patternSpacing: Double = 20.0,
        patternColorHex: String? = nil,
        mascotRelativePath: String? = nil,
        mascotPlacement: OneBoardMascotPlacement = .bottomRight,
        mascotSize: Double = 140,
        mascotOpacity: Double = 0.92,
        mascotOffsetX: Double = 12,
        mascotOffsetY: Double = 12
    ) {
        self.kind = kind
        self.gradientMode = gradientMode
        self.lightGradientStartHex = lightGradientStartHex
        self.lightGradientMidHex = Self.normalizedOptionalHex(lightGradientMidHex)
        self.lightGradientExtraHex = Self.normalizedOptionalHex(lightGradientExtraHex)
        self.lightGradientEndHex = lightGradientEndHex
        self.darkGradientStartHex = darkGradientStartHex
        self.darkGradientMidHex = Self.normalizedOptionalHex(darkGradientMidHex)
        self.darkGradientExtraHex = Self.normalizedOptionalHex(darkGradientExtraHex)
        self.darkGradientEndHex = darkGradientEndHex
        self.gradientAngle = gradientAngle
        self.wallpaperRelativePath = wallpaperRelativePath
        self.darkWallpaperRelativePath = Self.normalizedOptionalHex(darkWallpaperRelativePath)
        self.wallpaperContentMode = wallpaperContentMode
        self.wallpaperScale = min(2.5, max(0.5, wallpaperScale))
        self.wallpaperOffsetX = min(0.5, max(-0.5, wallpaperOffsetX))
        self.wallpaperOffsetY = min(0.5, max(-0.5, wallpaperOffsetY))
        self.wallpaperBrightness = min(0.4, max(-0.4, wallpaperBrightness))
        self.wallpaperSaturation = min(2.0, max(0.0, wallpaperSaturation))
        self.wallpaperBlur = wallpaperBlur
        self.wallpaperDimOpacity = wallpaperDimOpacity
        self.patternKind = patternKind
        self.patternOpacity = min(0.45, max(0.0, patternOpacity))
        self.patternSpacing = min(48.0, max(8.0, patternSpacing))
        self.patternColorHex = Self.normalizedOptionalHex(patternColorHex)
        self.mascotRelativePath = mascotRelativePath
        self.mascotPlacement = mascotPlacement
        self.mascotSize = min(280, max(60, mascotSize))
        self.mascotOpacity = min(1.0, max(0.1, mascotOpacity))
        self.mascotOffsetX = mascotOffsetX
        self.mascotOffsetY = mascotOffsetY
    }

    private static func normalizedOptionalHex(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case kind, gradientMode
        case lightGradientStartHex, lightGradientMidHex, lightGradientExtraHex, lightGradientEndHex
        case darkGradientStartHex, darkGradientMidHex, darkGradientExtraHex, darkGradientEndHex
        case gradientAngle, wallpaperRelativePath, darkWallpaperRelativePath
        case wallpaperContentMode, wallpaperScale, wallpaperOffsetX, wallpaperOffsetY
        case wallpaperBrightness, wallpaperSaturation, wallpaperBlur, wallpaperDimOpacity
        case patternKind, patternOpacity, patternSpacing, patternColorHex
        case mascotRelativePath, mascotPlacement, mascotSize, mascotOpacity, mascotOffsetX, mascotOffsetY
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = (try? c.decodeIfPresent(OneBoardBackgroundKind.self, forKey: .kind)) ?? .solid
        self.gradientMode = (try? c.decodeIfPresent(OneBoardGradientMode.self, forKey: .gradientMode)) ?? .linear
        self.lightGradientStartHex = try c.decodeIfPresent(String.self, forKey: .lightGradientStartHex)
        self.lightGradientMidHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .lightGradientMidHex))
        self.lightGradientExtraHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .lightGradientExtraHex))
        self.lightGradientEndHex = try c.decodeIfPresent(String.self, forKey: .lightGradientEndHex)
        self.darkGradientStartHex = try c.decodeIfPresent(String.self, forKey: .darkGradientStartHex)
        self.darkGradientMidHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .darkGradientMidHex))
        self.darkGradientExtraHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .darkGradientExtraHex))
        self.darkGradientEndHex = try c.decodeIfPresent(String.self, forKey: .darkGradientEndHex)
        self.gradientAngle = (try? c.decodeIfPresent(Double.self, forKey: .gradientAngle)) ?? 135
        self.wallpaperRelativePath = try c.decodeIfPresent(String.self, forKey: .wallpaperRelativePath)
        self.darkWallpaperRelativePath = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .darkWallpaperRelativePath))
        self.wallpaperContentMode = (try? c.decodeIfPresent(OneBoardWallpaperContentMode.self, forKey: .wallpaperContentMode)) ?? .fill
        self.wallpaperScale = min(2.5, max(0.5, (try? c.decodeIfPresent(Double.self, forKey: .wallpaperScale)) ?? 1.0))
        self.wallpaperOffsetX = min(0.5, max(-0.5, (try? c.decodeIfPresent(Double.self, forKey: .wallpaperOffsetX)) ?? 0.0))
        self.wallpaperOffsetY = min(0.5, max(-0.5, (try? c.decodeIfPresent(Double.self, forKey: .wallpaperOffsetY)) ?? 0.0))
        self.wallpaperBrightness = min(0.4, max(-0.4, (try? c.decodeIfPresent(Double.self, forKey: .wallpaperBrightness)) ?? 0.0))
        self.wallpaperSaturation = min(2.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .wallpaperSaturation)) ?? 1.0))
        self.wallpaperBlur = (try? c.decodeIfPresent(Double.self, forKey: .wallpaperBlur)) ?? 16
        self.wallpaperDimOpacity = (try? c.decodeIfPresent(Double.self, forKey: .wallpaperDimOpacity)) ?? 0.22
        self.patternKind = (try? c.decodeIfPresent(OneBoardBackgroundPattern.self, forKey: .patternKind)) ?? .none
        self.patternOpacity = min(0.45, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .patternOpacity)) ?? 0.08))
        self.patternSpacing = min(48.0, max(8.0, (try? c.decodeIfPresent(Double.self, forKey: .patternSpacing)) ?? 20.0))
        self.patternColorHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .patternColorHex))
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
    public var customFontFamily: String?
    public var bodyFontWeight: OneBoardFontWeightOption
    public var letterSpacing: Double
    public var lineSpacing: Double
    public var buttonFontSizeOffset: Double
    public var cardBorderColorHex: String?
    public var cardGradientEndHex: String?
    public var cardTopAccentHeight: Double
    public var cardInnerHighlightOpacity: Double
    public var cardRowHorizontalPadding: Double
    public var cardRowVerticalPaddingScale: Double
    public var buttonCornerRadius: Double?
    public var buttonBorderWidth: Double
    public var buttonShadowOpacity: Double
    public var buttonFontWeightBold: Bool
    public var dropdownBgHex: String?
    public var dropdownBorderHex: String?
    public var dropdownCornerRadius: Double?
    public var segmentedTrackBgHex: String?
    public var segmentedCornerRadius: Double?
    public var segmentedSelectedTextHex: String?
    public var inputBorderHex: String?
    public var inputCornerRadius: Double?
    public var inputHeight: Double
    public var toggleScale: Double
    public var iconCornerRatio: Double
    public var iconShadowOpacity: Double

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
        headingWeightBold: Bool = false,
        customFontFamily: String? = nil,
        bodyFontWeight: OneBoardFontWeightOption = .regular,
        letterSpacing: Double = 0.0,
        lineSpacing: Double = 2.0,
        buttonFontSizeOffset: Double = 0.0,
        cardBorderColorHex: String? = nil,
        cardGradientEndHex: String? = nil,
        cardTopAccentHeight: Double = 3.0,
        cardInnerHighlightOpacity: Double = 0.0,
        cardRowHorizontalPadding: Double = 20.0,
        cardRowVerticalPaddingScale: Double = 1.0,
        buttonCornerRadius: Double? = nil,
        buttonBorderWidth: Double = 1.0,
        buttonShadowOpacity: Double = 0.0,
        buttonFontWeightBold: Bool = false,
        dropdownBgHex: String? = nil,
        dropdownBorderHex: String? = nil,
        dropdownCornerRadius: Double? = nil,
        segmentedTrackBgHex: String? = nil,
        segmentedCornerRadius: Double? = nil,
        segmentedSelectedTextHex: String? = nil,
        inputBorderHex: String? = nil,
        inputCornerRadius: Double? = nil,
        inputHeight: Double = 30.0,
        toggleScale: Double = 1.0,
        iconCornerRatio: Double = 0.27,
        iconShadowOpacity: Double = 0.0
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
        self.customFontFamily = Self.normalizedOptionalHex(customFontFamily)
        self.bodyFontWeight = bodyFontWeight
        self.letterSpacing = min(2.5, max(-0.5, letterSpacing))
        self.lineSpacing = min(10.0, max(0.0, lineSpacing))
        self.buttonFontSizeOffset = min(4.0, max(-2.0, buttonFontSizeOffset))
        self.cardBorderColorHex = Self.normalizedOptionalHex(cardBorderColorHex)
        self.cardGradientEndHex = Self.normalizedOptionalHex(cardGradientEndHex)
        self.cardTopAccentHeight = min(8.0, max(2.0, cardTopAccentHeight))
        self.cardInnerHighlightOpacity = min(0.6, max(0.0, cardInnerHighlightOpacity))
        self.cardRowHorizontalPadding = min(32.0, max(10.0, cardRowHorizontalPadding))
        self.cardRowVerticalPaddingScale = min(1.6, max(0.6, cardRowVerticalPaddingScale))
        self.buttonCornerRadius = buttonCornerRadius.map { min(24.0, max(0.0, $0)) }
        self.buttonBorderWidth = min(2.5, max(0.0, buttonBorderWidth))
        self.buttonShadowOpacity = min(0.35, max(0.0, buttonShadowOpacity))
        self.buttonFontWeightBold = buttonFontWeightBold
        self.dropdownBgHex = Self.normalizedOptionalHex(dropdownBgHex)
        self.dropdownBorderHex = Self.normalizedOptionalHex(dropdownBorderHex)
        self.dropdownCornerRadius = dropdownCornerRadius.map { min(20.0, max(0.0, $0)) }
        self.segmentedTrackBgHex = Self.normalizedOptionalHex(segmentedTrackBgHex)
        self.segmentedCornerRadius = segmentedCornerRadius.map { min(20.0, max(0.0, $0)) }
        self.segmentedSelectedTextHex = Self.normalizedOptionalHex(segmentedSelectedTextHex)
        self.inputBorderHex = Self.normalizedOptionalHex(inputBorderHex)
        self.inputCornerRadius = inputCornerRadius.map { min(20.0, max(0.0, $0)) }
        self.inputHeight = min(38.0, max(24.0, inputHeight))
        self.toggleScale = min(1.2, max(0.8, toggleScale))
        self.iconCornerRatio = min(0.5, max(0.0, iconCornerRatio))
        self.iconShadowOpacity = min(0.4, max(0.0, iconShadowOpacity))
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
        case customFontFamily, bodyFontWeight, letterSpacing, lineSpacing, buttonFontSizeOffset
        case cardBorderColorHex, cardGradientEndHex, cardTopAccentHeight, cardInnerHighlightOpacity
        case cardRowHorizontalPadding, cardRowVerticalPaddingScale
        case buttonCornerRadius, buttonBorderWidth, buttonShadowOpacity, buttonFontWeightBold
        case dropdownBgHex, dropdownBorderHex, dropdownCornerRadius
        case segmentedTrackBgHex, segmentedCornerRadius, segmentedSelectedTextHex
        case inputBorderHex, inputCornerRadius, inputHeight, toggleScale
        case iconCornerRatio, iconShadowOpacity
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
        self.customFontFamily = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .customFontFamily))
        self.bodyFontWeight = (try? c.decodeIfPresent(OneBoardFontWeightOption.self, forKey: .bodyFontWeight)) ?? .regular
        self.letterSpacing = min(2.5, max(-0.5, (try? c.decodeIfPresent(Double.self, forKey: .letterSpacing)) ?? 0.0))
        self.lineSpacing = min(10.0, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .lineSpacing)) ?? 2.0))
        self.buttonFontSizeOffset = min(4.0, max(-2.0, (try? c.decodeIfPresent(Double.self, forKey: .buttonFontSizeOffset)) ?? 0.0))
        self.cardBorderColorHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .cardBorderColorHex))
        self.cardGradientEndHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .cardGradientEndHex))
        self.cardTopAccentHeight = min(8.0, max(2.0, (try? c.decodeIfPresent(Double.self, forKey: .cardTopAccentHeight)) ?? 3.0))
        self.cardInnerHighlightOpacity = min(0.6, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .cardInnerHighlightOpacity)) ?? 0.0))
        self.cardRowHorizontalPadding = min(32.0, max(10.0, (try? c.decodeIfPresent(Double.self, forKey: .cardRowHorizontalPadding)) ?? 20.0))
        self.cardRowVerticalPaddingScale = min(1.6, max(0.6, (try? c.decodeIfPresent(Double.self, forKey: .cardRowVerticalPaddingScale)) ?? 1.0))
        self.buttonCornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .buttonCornerRadius)).map { min(24.0, max(0.0, $0)) }
        self.buttonBorderWidth = min(2.5, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .buttonBorderWidth)) ?? 1.0))
        self.buttonShadowOpacity = min(0.35, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .buttonShadowOpacity)) ?? 0.0))
        self.buttonFontWeightBold = (try? c.decodeIfPresent(Bool.self, forKey: .buttonFontWeightBold)) ?? false
        self.dropdownBgHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .dropdownBgHex))
        self.dropdownBorderHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .dropdownBorderHex))
        self.dropdownCornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .dropdownCornerRadius)).map { min(20.0, max(0.0, $0)) }
        self.segmentedTrackBgHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .segmentedTrackBgHex))
        self.segmentedCornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .segmentedCornerRadius)).map { min(20.0, max(0.0, $0)) }
        self.segmentedSelectedTextHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .segmentedSelectedTextHex))
        self.inputBorderHex = Self.normalizedOptionalHex(try? c.decodeIfPresent(String.self, forKey: .inputBorderHex))
        self.inputCornerRadius = (try? c.decodeIfPresent(Double.self, forKey: .inputCornerRadius)).map { min(20.0, max(0.0, $0)) }
        self.inputHeight = min(38.0, max(24.0, (try? c.decodeIfPresent(Double.self, forKey: .inputHeight)) ?? 30.0))
        self.toggleScale = min(1.2, max(0.8, (try? c.decodeIfPresent(Double.self, forKey: .toggleScale)) ?? 1.0))
        self.iconCornerRatio = min(0.5, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .iconCornerRatio)) ?? 0.27))
        self.iconShadowOpacity = min(0.4, max(0.0, (try? c.decodeIfPresent(Double.self, forKey: .iconShadowOpacity)) ?? 0.0))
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
        var result = base
        let resolvedTint = iconTintMode ?? (sidebarIconStyle.map { $0 == .monochrome ? .monochrome : .multiColor } ?? base.iconTintMode)
        result.density = density ?? base.density
        result.cornerStyle = cornerStyle ?? base.cornerStyle
        result.surfaceMaterial = surfaceMaterial ?? base.surfaceMaterial
        result.sidebarIconStyle = resolvedTint == .monochrome ? .monochrome : .colorfulBadge
        result.cardStyle = cardStyle ?? base.cardStyle
        result.buttonStyle = buttonStyle ?? base.buttonStyle
        result.iconShape = iconShape ?? base.iconShape
        result.iconTintMode = resolvedTint
        if let cardBorderWidth { result.cardBorderWidth = min(3.0, max(0.0, cardBorderWidth)) }
        if let cardTopAccentHex { result.cardTopAccentHex = cardTopAccentHex }
        if let cardCornerBadge { result.cardCornerBadge = cardCornerBadge }
        if let cardOpacity { result.cardOpacity = min(1.0, max(0.2, cardOpacity)) }
        if let cardBlur { result.cardBlur = min(24.0, max(0.0, cardBlur)) }
        result.buttonShape = buttonShape ?? base.buttonShape
        result.buttonSize = buttonSize ?? base.buttonSize
        return result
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
    public var stickers: [OneBoardCanvasSticker]
    public var elementOverrides: [String: OneBoardElementStyleOverride]
    /// L2 同类组件覆写（key = LiveCanvasElementKind.rawValue，例如 settingsCard / primaryButton / cardTitle）。
    public var roleOverrides: [String: OneBoardElementStyleOverride]
    /// L3 页面/插件级组件覆写（pageID -> role -> override）。
    public var pageOverrides: [String: [String: OneBoardElementStyleOverride]]
    /// 可跨页复用的命名样式类定义（classID -> styleClass）。
    public var styleClasses: [String: OneBoardThemeStyleClass]
    /// 元素绑定的样式类（elementID -> classID）。
    public var elementClassBindings: [String: String]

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
        customIcons: [String: OneBoardCustomIconSpec] = [:],
        stickers: [OneBoardCanvasSticker] = [],
        elementOverrides: [String: OneBoardElementStyleOverride] = [:],
        roleOverrides: [String: OneBoardElementStyleOverride] = [:],
        pageOverrides: [String: [String: OneBoardElementStyleOverride]] = [:],
        styleClasses: [String: OneBoardThemeStyleClass] = [:],
        elementClassBindings: [String: String] = [:]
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
        self.stickers = stickers
        self.elementOverrides = elementOverrides
        self.roleOverrides = roleOverrides
        self.pageOverrides = pageOverrides
        self.styleClasses = styleClasses
        self.elementClassBindings = elementClassBindings
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, author, summary, isBuiltin, light, dark, style
        case background, layout, sidebar, customIcons, stickers, elementOverrides
        case roleOverrides, pageOverrides, styleClasses, elementClassBindings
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
        self.stickers = (try? c.decodeIfPresent([OneBoardCanvasSticker].self, forKey: .stickers)) ?? []
        self.elementOverrides = (try? c.decodeIfPresent([String: OneBoardElementStyleOverride].self, forKey: .elementOverrides)) ?? [:]
        self.roleOverrides = (try? c.decodeIfPresent([String: OneBoardElementStyleOverride].self, forKey: .roleOverrides)) ?? [:]
        self.pageOverrides = (try? c.decodeIfPresent([String: [String: OneBoardElementStyleOverride]].self, forKey: .pageOverrides)) ?? [:]
        self.styleClasses = (try? c.decodeIfPresent([String: OneBoardThemeStyleClass].self, forKey: .styleClasses)) ?? [:]
        self.elementClassBindings = (try? c.decodeIfPresent([String: String].self, forKey: .elementClassBindings)) ?? [:]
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
