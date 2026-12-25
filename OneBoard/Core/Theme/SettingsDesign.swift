import AppKit
import OneBoardCore
import SwiftUI

/// 设置与工具外壳共用视觉令牌，不参与截图原图或标注颜色。
public enum SettingsPalette {
    private static func dynamicColor(
        lightKey: KeyPath<OneBoardThemePaletteTokens, String>,
        darkKey: KeyPath<OneBoardThemePaletteTokens, String>,
        lightFallback: NSColor,
        darkFallback: NSColor
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let snap = OneBoardThemeManager.currentSnapshot()
            if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return OneBoardThemeColorParser.nsColor(fromHex: snap.theme.dark[keyPath: darkKey], fallback: darkFallback)
            }
            return OneBoardThemeColorParser.nsColor(fromHex: snap.theme.light[keyPath: lightKey], fallback: lightFallback)
        })
    }

    public static func resolved(
        _ keyPath: KeyPath<OneBoardThemePaletteTokens, String>,
        colorScheme: ColorScheme,
        fallback: NSColor
    ) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        let hex = colorScheme == .dark ? snap.theme.dark[keyPath: keyPath] : snap.theme.light[keyPath: keyPath]
        return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: fallback))
    }

    public static var accent: Color {
        dynamicColor(
            lightKey: \.accent,
            darkKey: \.accent,
            lightFallback: NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1),
            darkFallback: NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1)
        )
    }
    public static let teal = Color(nsColor: .systemTeal)
    public static let ink = Color.primary
    public static let muted = Color.secondary
    public static var canvas: Color {
        dynamicColor(
            lightKey: \.canvas,
            darkKey: \.canvas,
            lightFallback: NSColor(white: 0.96, alpha: 1),
            darkFallback: NSColor(white: 0.14, alpha: 1)
        )
    }
    public static var surface: Color {
        dynamicColor(
            lightKey: \.surface,
            darkKey: \.surface,
            lightFallback: .white,
            darkFallback: NSColor(white: 0.18, alpha: 1)
        )
    }
    public static var border: Color {
        dynamicColor(
            lightKey: \.border,
            darkKey: \.border,
            lightFallback: NSColor.black.withAlphaComponent(0.09),
            darkFallback: NSColor.white.withAlphaComponent(0.09)
        )
    }
    public static var hover: Color {
        dynamicColor(
            lightKey: \.hover,
            darkKey: \.hover,
            lightFallback: NSColor.black.withAlphaComponent(0.055),
            darkFallback: NSColor.white.withAlphaComponent(0.055)
        )
    }
    public static var onAccent: Color {
        dynamicColor(
            lightKey: \.onAccent,
            darkKey: \.onAccent,
            lightFallback: .white,
            darkFallback: .black
        )
    }

    public static func resolvedTextPrimary(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        let hex = colorScheme == .dark ? snap.theme.dark.textPrimary : snap.theme.light.textPrimary
        if let hex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .labelColor))
        }
        return .primary
    }

    public static func resolvedTextSecondary(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        let hex = colorScheme == .dark ? snap.theme.dark.textSecondary : snap.theme.light.textSecondary
        if let hex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .secondaryLabelColor))
        }
        return .secondary
    }

    public static func resolvedInputBackground(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.inputBgHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .textBackgroundColor))
        }
        return resolved(
            \.hover,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)
        )
    }

    public static func resolvedInputFocusBorder(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.inputFocusBorderHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .controlAccentColor))
        }
        return resolved(
            \.accent,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
        )
    }

    public static func resolvedSegmentedAccent(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.segmentedAccentHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .controlAccentColor))
        }
        return resolved(
            \.accent,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
        )
    }

    public static var success: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let snap = OneBoardThemeManager.currentSnapshot()
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? snap.theme.dark.success : snap.theme.light.success
            if let hex, !hex.isEmpty {
                return OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemGreen)
            }
            return .systemGreen
        })
    }

    public static var warning: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let snap = OneBoardThemeManager.currentSnapshot()
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? snap.theme.dark.warning : snap.theme.light.warning
            if let hex, !hex.isEmpty {
                return OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemOrange)
            }
            return .systemOrange
        })
    }

    public static var destructive: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let snap = OneBoardThemeManager.currentSnapshot()
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? snap.theme.dark.destructive : snap.theme.light.destructive
            if let hex, !hex.isEmpty {
                return OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemRed)
            }
            return .systemRed
        })
    }

    public static func resolvedDropdownBackground(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.dropdownBgHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .controlBackgroundColor))
        }
        return resolved(\.surface, colorScheme: colorScheme, fallback: colorScheme == .dark ? NSColor(white: 0.18, alpha: 1) : .white)
    }

    public static func resolvedDropdownBorder(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.dropdownBorderHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .separatorColor))
        }
        return resolved(\.border, colorScheme: colorScheme, fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.09))
    }

    public static func resolvedSegmentedTrack(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.segmentedTrackBgHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .controlBackgroundColor))
        }
        return resolved(\.hover, colorScheme: colorScheme, fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)).opacity(0.65)
    }

    public static func resolvedSegmentedSelectedText(colorScheme: ColorScheme) -> Color? {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.segmentedSelectedTextHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .labelColor))
        }
        return nil
    }

    public static func resolvedInputBorder(colorScheme: ColorScheme) -> Color {
        let snap = OneBoardThemeManager.currentSnapshot()
        if let hex = snap.style.inputBorderHex, !hex.isEmpty {
            return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .separatorColor))
        }
        return .clear
    }
}

/// 统一解析主题字体（优先使用本机自定义字体家族，否则回退至系统字体设计风格）。
public enum OneBoardFontResolver {
    public static func font(
        size: CGFloat,
        weight: Font.Weight = .regular,
        style: OneBoardThemeStyleTokens? = nil
    ) -> Font {
        let resolved = style ?? OneBoardThemeManager.currentSnapshot().style
        if let family = resolved.customFontFamily, !family.isEmpty {
            return Font.custom(family, size: size).weight(weight)
        }
        return .system(size: size, weight: weight, design: resolved.fontDesign.swiftUIDesign)
    }
}

public extension Notification.Name {
    static let oneBoardLiveCanvasSelectionState = Notification.Name("OneBoardLiveCanvasSelectionState")
    static let oneBoardLiveCanvasPluginTargetReport = Notification.Name("OneBoardLiveCanvasPluginTargetReport")
    static let oneBoardLiveCanvasRequestRefresh = Notification.Name("OneBoardLiveCanvasRequestRefresh")
}

public enum LiveCanvasElementKind: String, CaseIterable, Hashable, Sendable {
    case windowBackground
    case pluginSlot
    case sidebarContainer
    case sidebarSearch
    case sidebarItem
    case sidebarGroupHeader
    case brandHeader
    case pageHeaderBar
    case pageHeader
    case sectionHeader
    case sectionFooter
    case settingsCard
    case subCard
    case cardRow
    case divider
    case bodyText
    case cardTitle
    case cardSubtitle
    case swatchPreview
    case themeSwatchCard
    case button
    case primaryButton
    case secondaryButton
    case iconButton
    case dropdown
    case toggle
    case input
    case segmented
    case statusBadge
    case control
    case icon
    case sticker

    public var localizedTitle: String {
        switch self {
        case .windowBackground: return L10n.tr("窗口背景")
        case .pluginSlot: return L10n.tr("插件容器")
        case .subCard: return L10n.tr("内嵌子卡片")
        case .cardTitle: return L10n.tr("卡片标题")
        case .cardSubtitle: return L10n.tr("说明文字")
        case .swatchPreview: return L10n.tr("色块预览")
        case .primaryButton: return L10n.tr("主要按钮")
        case .secondaryButton: return L10n.tr("次要按钮")
        case .iconButton: return L10n.tr("图标按钮")
        case .sidebarContainer: return L10n.tr("侧栏容器")
        case .sidebarSearch: return L10n.tr("侧栏搜索框")
        case .sidebarItem: return L10n.tr("侧栏导航项")
        case .sidebarGroupHeader: return L10n.tr("侧栏分组标题")
        case .brandHeader: return L10n.tr("品牌标题")
        case .pageHeaderBar: return L10n.tr("页眉栏")
        case .pageHeader: return L10n.tr("页眉标题")
        case .sectionHeader: return L10n.tr("分组标题")
        case .sectionFooter: return L10n.tr("辅助说明")
        case .settingsCard: return L10n.tr("设置卡片")
        case .cardRow: return L10n.tr("设置行")
        case .divider: return L10n.tr("分割线")
        case .bodyText: return L10n.tr("正文文字")
        case .themeSwatchCard: return L10n.tr("主题预设卡片")
        case .button: return L10n.tr("按钮")
        case .dropdown: return L10n.tr("下拉选择框")
        case .toggle: return L10n.tr("开关控件")
        case .input: return L10n.tr("输入框")
        case .segmented: return L10n.tr("分段选择器")
        case .statusBadge: return L10n.tr("状态徽章")
        case .control: return L10n.tr("按钮与表单控件")
        case .icon: return L10n.tr("图标")
        case .sticker: return L10n.tr("自由贴纸")
        }
    }

    public var hitPriority: Int {
        switch self {
        case .sticker: return 95
        case .icon: return 85
        case .iconButton: return 80
        case .primaryButton, .secondaryButton: return 78
        case .button, .dropdown, .toggle, .input, .segmented, .control: return 75
        case .swatchPreview: return 72
        case .cardTitle, .cardSubtitle: return 70
        case .statusBadge, .bodyText, .pageHeader, .sectionHeader, .sectionFooter, .sidebarGroupHeader, .divider: return 65
        case .brandHeader: return 60
        case .sidebarSearch, .sidebarItem, .themeSwatchCard: return 55
        case .subCard: return 50
        case .cardRow: return 45
        case .settingsCard: return 35
        case .pageHeaderBar: return 25
        case .sidebarContainer: return 20
        case .pluginSlot: return 15
        case .windowBackground: return 10
        }
    }

    public var prefersTypographyFirst: Bool {
        switch self {
        case .sectionHeader, .sectionFooter, .bodyText, .cardTitle, .cardSubtitle,
             .pageHeader, .sidebarGroupHeader,
             .primaryButton, .secondaryButton, .button:
            return true
        default:
            return false
        }
    }

    public var inspectorCapabilities: LiveCanvasElementCapabilities {
        switch self {
        case .sectionHeader, .sectionFooter, .bodyText, .cardTitle, .cardSubtitle,
             .pageHeader, .sidebarGroupHeader:
            return [.textColor, .fontScale, .opacity, .hideable]
        case .divider:
            return [.borderColor, .borderWidth, .opacity, .hideable]
        case .toggle:
            return [.accentColor, .opacity, .hideable]
        case .swatchPreview:
            return [.backgroundFill, .cornerRadius, .opacity, .hideable]
        case .primaryButton, .secondaryButton, .button:
            return [.textColor, .fontScale, .accentColor, .backgroundFill, .gradientEnd, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .shadow, .opacity, .hideable]
        case .iconButton:
            return [.accentColor, .textColor, .fontScale, .backgroundFill, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .opacity, .hideable]
        case .icon:
            return [.accentColor, .textColor, .fontScale, .backgroundFill, .gradientEnd, .cornerRadius, .borderColor, .borderWidth, .shadow, .opacity, .hideable]
        case .dropdown, .segmented, .control, .statusBadge:
            return [.textColor, .fontScale, .accentColor, .backgroundFill, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .opacity, .hideable]
        case .input, .sidebarSearch:
            return [.textColor, .fontScale, .accentColor, .backgroundFill, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .shadow, .opacity, .hideable]
        case .cardRow:
            return [.textColor, .backgroundFill, .gradientEnd, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .opacity, .hideable]
        case .sidebarItem:
            return [.textColor, .fontScale, .accentColor, .backgroundFill, .gradientEnd, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .shadow, .opacity, .hideable]
        case .brandHeader:
            return [.textColor, .fontScale, .backgroundFill, .gradientEnd, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .shadow, .opacity, .hideable]
        case .themeSwatchCard:
            return [.textColor, .backgroundFill, .gradientEnd, .opacity, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .topAccent, .cornerBadge, .shadow, .hideable]
        case .settingsCard, .subCard, .pageHeaderBar, .pluginSlot:
            return [.backgroundFill, .gradientEnd, .opacity, .blur, .cornerRadius, .borderColor, .borderWidth, .paddingScale, .topAccent, .cornerBadge, .shadow, .hideable]
        case .sidebarContainer:
            return [.backgroundFill, .gradientEnd, .opacity, .blur, .cornerRadius, .borderColor, .borderWidth, .shadow, .hideable]
        case .windowBackground, .sticker:
            return []
        }
    }
}

public struct LiveCanvasElementCapabilities: OptionSet, Sendable, Hashable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let textColor      = Self(rawValue: 1 << 0)
    public static let fontScale      = Self(rawValue: 1 << 1)
    public static let accentColor    = Self(rawValue: 1 << 2)
    public static let backgroundFill = Self(rawValue: 1 << 3)
    public static let gradientEnd    = Self(rawValue: 1 << 4)
    public static let blur           = Self(rawValue: 1 << 5)
    public static let cornerRadius   = Self(rawValue: 1 << 6)
    public static let borderColor    = Self(rawValue: 1 << 7)
    public static let borderWidth    = Self(rawValue: 1 << 8)
    public static let paddingScale   = Self(rawValue: 1 << 9)
    public static let shadow         = Self(rawValue: 1 << 10)
    public static let topAccent      = Self(rawValue: 1 << 11)
    public static let cornerBadge    = Self(rawValue: 1 << 12)
    public static let opacity        = Self(rawValue: 1 << 13)
    public static let hideable       = Self(rawValue: 1 << 14)

    public static let all: LiveCanvasElementCapabilities = [
        .textColor, .fontScale, .accentColor,
        .backgroundFill, .gradientEnd, .blur,
        .cornerRadius, .borderColor, .borderWidth,
        .paddingScale, .shadow, .topAccent, .cornerBadge,
        .opacity, .hideable,
    ]
}

private struct LiveCanvasPageIDKey: EnvironmentKey {
    static let defaultValue: String = "page"
}

public extension EnvironmentValues {
    var liveCanvasPageID: String {
        get { self[LiveCanvasPageIDKey.self] }
        set { self[LiveCanvasPageIDKey.self] = newValue }
    }
}

public struct LiveCanvasTargetFrame: Equatable, Sendable {
    public let id: String
    public let kind: LiveCanvasElementKind
    public let label: String
    public let rect: CGRect
    public let pageID: String

    public init(id: String, kind: LiveCanvasElementKind, label: String, rect: CGRect, pageID: String = "") {
        self.id = id
        self.kind = kind
        self.label = label
        self.rect = rect
        self.pageID = pageID
    }
}

public struct LiveCanvasTargetsPreferenceKey: PreferenceKey {
    public static let defaultValue: [LiveCanvasTargetFrame] = []
    public static func reduce(value: inout [LiveCanvasTargetFrame], nextValue: () -> [LiveCanvasTargetFrame]) {
        value.append(contentsOf: nextValue())
    }
}

private struct IsLiveThemeCanvasSelectingKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

public extension EnvironmentValues {
    var isLiveThemeCanvasSelecting: Bool {
        get { self[IsLiveThemeCanvasSelectingKey.self] }
        set { self[IsLiveThemeCanvasSelectingKey.self] = newValue }
    }
}

private struct LiveCanvasClipRectKey: EnvironmentKey {
    static let defaultValue: CGRect? = nil
}

public extension EnvironmentValues {
    var liveCanvasClipRect: CGRect? {
        get { self[LiveCanvasClipRectKey.self] }
        set { self[LiveCanvasClipRectKey.self] = newValue }
    }
}

private struct LiveCanvasScrollViewportModifier: ViewModifier {
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting
    @State private var viewportRect: CGRect? = nil

    func body(content: Content) -> some View {
        content
            .background {
                if isSelecting {
                    GeometryReader { geo in
                        let frame = geo.frame(in: .named("LiveCanvasRoot"))
                        Color.clear
                            .onAppear { viewportRect = frame }
                            .onChange(of: frame) { _, next in
                                viewportRect = next
                            }
                    }
                }
            }
            .environment(\.liveCanvasClipRect, isSelecting ? viewportRect : nil)
    }
}

public extension View {
    func liveCanvasScrollViewport() -> some View {
        modifier(LiveCanvasScrollViewportModifier())
    }
}

private struct LiveCanvasTargetModifier: ViewModifier {
    let id: String
    let kind: LiveCanvasElementKind
    let label: String?
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting
    @Environment(\.liveCanvasPageID) private var pageID
    @Environment(\.liveCanvasClipRect) private var clipRect

    func body(content: Content) -> some View {
        content.background {
            if isSelecting {
                GeometryReader { geo in
                    let rawFrame = geo.frame(in: .named("LiveCanvasRoot"))
                    let visibleFrame: CGRect = {
                        guard let clipRect, clipRect.width > 1, clipRect.height > 1 else {
                            return rawFrame
                        }
                        return rawFrame.intersection(clipRect)
                    }()
                    let isVisible = !visibleFrame.isNull && visibleFrame.width > 1 && visibleFrame.height > 1
                    Color.clear.preference(
                        key: LiveCanvasTargetsPreferenceKey.self,
                        value: isVisible
                            ? [LiveCanvasTargetFrame(id: id, kind: kind, label: label ?? kind.localizedTitle, rect: visibleFrame, pageID: pageID)]
                            : []
                    )
                }
            }
        }
    }
}

public extension View {
    func liveCanvasTarget(id: String, kind: LiveCanvasElementKind, label: String? = nil) -> some View {
        modifier(LiveCanvasTargetModifier(id: id, kind: kind, label: label))
    }
}

public enum InterfaceMetrics {
    public static var panelRadius: CGFloat {
        OneBoardThemeManager.currentSnapshot().style.cornerStyle.panelRadius
    }
    public static var cardRadius: CGFloat {
        let style = OneBoardThemeManager.currentSnapshot().style
        if let px = style.cardCornerRadius {
            return CGFloat(px)
        }
        return style.cornerStyle.cardRadius
    }
    public static var controlRadius: CGFloat {
        OneBoardThemeManager.currentSnapshot().style.cornerStyle.controlRadius
    }
    public static var controlHeight: CGFloat {
        OneBoardThemeManager.currentSnapshot().style.density.controlHeight
    }
    public static var panelInset: CGFloat {
        let style = OneBoardThemeManager.currentSnapshot().style
        return style.density.panelInset * CGFloat(style.cardPaddingScale)
    }
    public static var pageInset: CGFloat {
        let style = OneBoardThemeManager.currentSnapshot().style
        return style.density.pageInset * CGFloat(style.cardPaddingScale)
    }
}

public struct SettingsBackdrop: View {
    @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting
    @Environment(\.liveCanvasPageID) private var envPageID

    public init() {}
    public var body: some View {
        let _ = themeManager.revision
        let effective = themeManager.effectiveTheme
        let bg = effective.background
        let resolvedCanvas = SettingsPalette.resolved(
            \.canvas,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.96, alpha: 1)
        )
        ZStack {
            backgroundLayer(effective: effective, bg: bg, resolvedCanvas: resolvedCanvas)
            if bg.patternKind != .none && bg.patternOpacity > 0.005 {
                backgroundPatternOverlay(bg: bg)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .liveCanvasTarget(id: "window:background", kind: .windowBackground, label: L10n.tr("窗口背景"))
    }

    @ViewBuilder
    private func backgroundLayer(effective: OneBoardThemeDefinition, bg: OneBoardBackgroundConfig, resolvedCanvas: Color) -> some View {
        switch bg.kind {
        case .solid:
            resolvedCanvas
        case .translucent:
            ZStack {
                AcrylicVisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
                resolvedCanvas.opacity(0.65)
            }
        case .gradient:
            let rawHexes: [String?] = colorScheme == .dark
                ? [bg.darkGradientStartHex ?? effective.dark.canvas, bg.darkGradientMidHex, bg.darkGradientExtraHex, bg.darkGradientEndHex ?? effective.dark.surface]
                : [bg.lightGradientStartHex ?? effective.light.canvas, bg.lightGradientMidHex, bg.lightGradientExtraHex, bg.lightGradientEndHex ?? effective.light.surface]
            let colors = rawHexes.compactMap { hex -> Color? in
                guard let hex, !hex.isEmpty else { return nil }
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .windowBackgroundColor))
            }
            if bg.gradientMode == .radial {
                RadialGradient(
                    colors: colors.isEmpty ? [resolvedCanvas] : colors,
                    center: .center,
                    startRadius: 20,
                    endRadius: 680
                )
            } else {
                let rad = bg.gradientAngle * .pi / 180.0
                let dx = cos(rad) * 0.5
                let dy = sin(rad) * 0.5
                LinearGradient(
                    colors: colors.isEmpty ? [resolvedCanvas] : colors,
                    startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                    endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
                )
            }
        case .wallpaper:
            let chosenPath = (colorScheme == .dark ? (bg.darkWallpaperRelativePath ?? bg.wallpaperRelativePath) : bg.wallpaperRelativePath)
            if let path = chosenPath,
               let nsImage = themeManager.loadAssetImage(relativePath: path, themeID: effective.id) {
                GeometryReader { geo in
                    ZStack {
                        wallpaperImage(nsImage: nsImage, mode: bg.wallpaperContentMode, size: geo.size)
                            .scaleEffect(CGFloat(bg.wallpaperScale))
                            .offset(
                                x: CGFloat(bg.wallpaperOffsetX) * geo.size.width,
                                y: CGFloat(bg.wallpaperOffsetY) * geo.size.height
                            )
                            .brightness(bg.wallpaperBrightness)
                            .saturation(bg.wallpaperSaturation)
                            .blur(radius: bg.wallpaperBlur)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                        resolvedCanvas.opacity(bg.wallpaperDimOpacity)
                    }
                }
            } else {
                resolvedCanvas
            }
        }
    }

    @ViewBuilder
    private func wallpaperImage(nsImage: NSImage, mode: OneBoardWallpaperContentMode, size: CGSize) -> some View {
        switch mode {
        case .fill:
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
        case .fit:
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
        case .tile:
            Image(nsImage: nsImage)
                .resizable(resizingMode: .tile)
                .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private func backgroundPatternOverlay(bg: OneBoardBackgroundConfig) -> some View {
        let tint: Color = {
            if let hex = bg.patternColorHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .labelColor))
            }
            return colorScheme == .dark ? .white : .black
        }()
        let spacing = max(8.0, bg.patternSpacing)
        let opacity = bg.patternOpacity

        Canvas { context, size in
            switch bg.patternKind {
            case .none:
                break
            case .dots:
                let dotSize: CGFloat = 1.6
                var y: CGFloat = spacing * 0.5
                while y < size.height {
                    var x: CGFloat = spacing * 0.5
                    while x < size.width {
                        context.fill(Path(ellipseIn: CGRect(x: x - dotSize * 0.5, y: y - dotSize * 0.5, width: dotSize, height: dotSize)), with: .color(tint.opacity(opacity)))
                        x += spacing
                    }
                    y += spacing
                }
            case .grid:
                var path = Path()
                var x: CGFloat = 0
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += spacing
                }
                var y: CGFloat = 0
                while y < size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += spacing
                }
                context.stroke(path, with: .color(tint.opacity(opacity)), lineWidth: 0.6)
            case .noise:
                let step = max(6.0, spacing * 0.45)
                var seed: UInt64 = 0x5DEECE66D
                var y: CGFloat = 0
                while y < size.height {
                    var x: CGFloat = 0
                    while x < size.width {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        let alphaFactor = Double((seed >> 40) & 0xFF) / 255.0
                        if alphaFactor > 0.42 {
                            let rect = CGRect(x: x, y: y, width: 1.5, height: 1.5)
                            context.fill(Path(rect), with: .color(tint.opacity(opacity * alphaFactor)))
                        }
                        x += step
                    }
                    y += step
                }
            }
        }
    }
}

/// 渲染指定层级（底层背景 / 前景透传）的自由装饰贴纸图层。
public struct SettingsStickerLayerOverlay: View {
    public let layer: OneBoardCanvasSticker.Layer
    public let canvasSize: CGSize
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    public init(layer: OneBoardCanvasSticker.Layer, canvasSize: CGSize) {
        self.layer = layer
        self.canvasSize = canvasSize
    }

    public var body: some View {
        let _ = themeManager.revision
        let effective = themeManager.effectiveTheme
        let items = effective.stickers.filter { $0.isVisible && $0.layer == layer }

        if canvasSize.width > 0 && canvasSize.height > 0 && !items.isEmpty {
            ZStack {
                ForEach(items) { sticker in
                    stickerNode(sticker, themeID: effective.id)
                        .opacity(sticker.opacity)
                        .scaleEffect(x: sticker.flipHorizontal ? -1 : 1, y: sticker.flipVertical ? -1 : 1)
                        .rotationEffect(.degrees(sticker.rotation))
                        .position(stickerPosition(for: sticker, in: canvasSize))
                        .liveCanvasTarget(id: "sticker:\(sticker.id)", kind: .sticker, label: sticker.name)
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .allowsHitTesting(false)
        }
    }

    private func stickerPosition(for sticker: OneBoardCanvasSticker, in size: CGSize) -> CGPoint {
        let halfW = CGFloat(sticker.width) * 0.5
        let inset = CGFloat(sticker.safeInset ?? 64.0)
        switch sticker.anchor ?? .ratio {
        case .ratio:
            return CGPoint(x: CGFloat(sticker.xRatio) * size.width, y: CGFloat(sticker.yRatio) * size.height)
        case .topLeft:
            return CGPoint(x: 16 + halfW, y: inset + halfW * 0.65)
        case .topRight:
            return CGPoint(x: size.width - 16 - halfW, y: inset + halfW * 0.65)
        case .bottomLeft:
            return CGPoint(x: 16 + halfW, y: size.height - inset - halfW * 0.65)
        case .bottomRight:
            return CGPoint(x: size.width - 16 - halfW, y: size.height - inset - halfW * 0.65)
        }
    }

    @ViewBuilder
    private func stickerNode(_ sticker: OneBoardCanvasSticker, themeID: String) -> some View {
        let w = CGFloat(sticker.width)
        let fg: Color = sticker.colorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor))
        } ?? Color.primary
        let bg: Color? = sticker.backgroundHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
        }
        let shape = RoundedRectangle(cornerRadius: CGFloat(sticker.cornerRadius), style: .continuous)

        let raw: AnyView = {
            switch sticker.kind {
            case .image:
                if let img = themeManager.loadAssetImage(relativePath: sticker.value, themeID: themeID) {
                    return AnyView(
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: w)
                    )
                }
                return AnyView(
                    Image(systemName: "photo")
                        .font(.system(size: min(48, w * 0.45)))
                        .foregroundStyle(fg.opacity(0.6))
                        .frame(width: w, height: w * 0.7)
                )
            case .emoji:
                return AnyView(
                    Text(sticker.value)
                        .font(.system(size: max(18, w * 0.65)))
                        .frame(minWidth: w * 0.5, minHeight: w * 0.5)
                )
            case .sfSymbol:
                return AnyView(
                    Image(systemName: sticker.value)
                        .font(.system(size: max(16, w * 0.55), weight: .semibold))
                        .foregroundStyle(fg)
                        .frame(width: w * 0.72, height: w * 0.72)
                )
            case .text:
                return AnyView(
                    Text(sticker.value)
                        .font(OneBoardFontResolver.font(size: max(11, min(36, w * 0.16)), weight: .semibold))
                        .foregroundStyle(fg)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                )
            }
        }()

        raw
            .background {
                if let bg {
                    shape.fill(bg)
                }
            }
            .clipShape(shape)
            .shadow(color: Color.black.opacity(sticker.shadowRadius > 0.5 ? 0.22 : 0), radius: CGFloat(sticker.shadowRadius), y: 2)
    }
}

public struct SettingsCard<Content: View>: View {
    public var elementID: String? = nil
    public var canvasLabel: String? = nil
    public var kind: LiveCanvasElementKind = .settingsCard
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    @State private var autoID = String(UUID().uuidString.prefix(8)).lowercased()
    @ViewBuilder public var content: Content

    public init(elementID: String? = nil, canvasLabel: String? = nil, kind: LiveCanvasElementKind = .settingsCard, @ViewBuilder content: () -> Content) {
        self.elementID = elementID
        self.canvasLabel = canvasLabel
        self.kind = kind
        self.content = content()
    }

    public var body: some View {
        let _ = themeManager.revision
        let resolvedID = elementID ?? "card:\(envPageID):\(autoID)"
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle(elementID: resolvedID, role: kind.rawValue)
            .liveCanvasTarget(id: resolvedID, kind: kind, label: canvasLabel ?? kind.localizedTitle)
    }
}

/// 使用 Section 的公开子视图 API 保留现有控件及绑定，支持单列与双列网格布局。
public struct SettingsForm<Content: View>: View {
    public var inset: CGFloat? = nil
    public var pageID: String? = nil
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    @ViewBuilder public var content: Content
    public init(inset: CGFloat? = nil, pageID: String? = nil, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.pageID = pageID
        self.content = content()
    }
    public var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let density = style.density
        let layout = themeManager.resolvedLayout.contentLayout
        let resolvedInset = inset ?? density.pageInset
        let sectionSpacing = density.sectionSpacing * CGFloat(style.cardSpacingScale)
        let activePageID = pageID ?? envPageID
            let bg = themeManager.effectiveTheme.background
            let hasBottomMascot = bg.mascotRelativePath != nil
                && (bg.mascotPlacement == .bottomRight || bg.mascotPlacement == .bottomLeft)
            let bottomPadding = hasBottomMascot ? max(28, CGFloat(bg.mascotSize) * 0.65) : 28
            return ScrollView {
            Group(sections: content) { sections in
                let indexedSections = Array(sections.enumerated())
                if layout == .twoColumn {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 18, alignment: .top),
                            GridItem(.flexible(), spacing: 18, alignment: .top),
                        ],
                        alignment: .leading,
                        spacing: sectionSpacing
                    ) {
                        ForEach(indexedSections, id: \.element.id) { index, section in
                            sectionCard(section, sectionIndex: index, pageID: activePageID, density: density, style: style)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: sectionSpacing) {
                        ForEach(indexedSections, id: \.element.id) { index, section in
                            sectionCard(section, sectionIndex: index, pageID: activePageID, density: density, style: style)
                        }
                    }
                }
            }
            .padding(.horizontal, resolvedInset)
            .padding(.top, 8)
            .padding(.bottom, bottomPadding)
        }
        .liveCanvasScrollViewport()
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .labeledContentStyle(SettingsFieldStyle())
        .toggleStyle(SettingsToggleStyle())
        .controlSize(.regular)
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }

    @ViewBuilder
    private func sectionCard(_ section: SectionConfiguration, sectionIndex: Int, pageID: String, density: OneBoardInterfaceDensity, style: OneBoardThemeStyleTokens) -> some View {
        let cardElementID = "card:\(pageID):\(sectionIndex)"
        let headerElementID = "sectionHeader:\(pageID):\(sectionIndex)"
        let footerElementID = "sectionFooter:\(pageID):\(sectionIndex)"
        let headerOverride = themeManager.resolvedOverride(elementID: headerElementID, role: "sectionHeader", pageID: pageID)
        let footerOverride = themeManager.resolvedOverride(elementID: footerElementID, role: "sectionFooter", pageID: pageID)
        let cardOverride = themeManager.resolvedOverride(elementID: cardElementID, role: "settingsCard", pageID: pageID)
        let rowPadX = CGFloat(style.cardRowHorizontalPadding) * CGFloat(cardOverride?.paddingScale ?? 1.0)
        let rowPadY = density.rowVerticalPadding * CGFloat(style.cardRowVerticalPaddingScale) * CGFloat(cardOverride?.paddingScale ?? 1.0)
        let indexedRows = Array(section.content.enumerated())

        VStack(alignment: .leading, spacing: 10) {
            if !section.header.isEmpty {
                let headerPadX = CGFloat(4) * CGFloat(headerOverride?.paddingScale ?? 1.0)
                let headerPadY = headerOverride?.backgroundHex != nil ? CGFloat(3) * CGFloat(headerOverride?.paddingScale ?? 1.0) : 0
                VStack(alignment: .leading, spacing: 6) { ForEach(section.header) { $0 } }
                    .font(OneBoardFontResolver.font(
                        size: 12 * style.fontScale * style.sectionHeaderScale * (headerOverride?.fontScale ?? 1.0),
                        weight: style.headingWeightBold ? .bold : .semibold,
                        style: style
                    ))
                    .foregroundStyle(headerOverride?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                    .padding(.horizontal, headerPadX)
                    .padding(.vertical, headerPadY)
                    .background {
                        if let bgHex = headerOverride?.backgroundHex, !bgHex.isEmpty {
                            RoundedRectangle(cornerRadius: CGFloat(headerOverride?.cornerRadius ?? 6), style: .continuous)
                                .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)))
                        }
                    }
                    .opacity(headerOverride?.isHidden == true ? 0.25 : (headerOverride?.opacity ?? 1.0))
                    .liveCanvasTarget(id: headerElementID, kind: .sectionHeader)
            }
            SettingsCard(
                elementID: cardElementID,
                canvasLabel: L10n.format("设置卡片 #%@", String(sectionIndex + 1))
            ) {
                VStack(spacing: 0) {
                    ForEach(indexedRows, id: \.element.id) { rowIndex, row in
                        let rowElementID = "cardRow:\(pageID):\(sectionIndex):\(rowIndex)"
                        let rowOv = themeManager.resolvedOverride(elementID: rowElementID, role: "cardRow", pageID: pageID)
                        let rowCorner = CGFloat(rowOv?.cornerRadius ?? 0)
                        if rowIndex > 0 {
                            let dividerID = "divider:\(pageID):\(sectionIndex):\(rowIndex)"
                            let divOv = themeManager.resolvedOverride(elementID: dividerID, role: "divider", pageID: pageID)
                            let divColor = (divOv?.borderColorHex ?? divOv?.backgroundHex).flatMap {
                                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
                            }
                            Group {
                                if let divColor {
                                    Rectangle()
                                        .fill(divColor)
                                        .frame(height: max(0.5, CGFloat(divOv?.borderWidth ?? 1.0)))
                                } else {
                                    Divider()
                                }
                            }
                            .opacity(divOv?.isHidden == true ? 0.0 : (divOv?.opacity ?? style.cardDividerOpacity))
                            .padding(.horizontal, rowPadX)
                            .overlay {
                                Color.clear
                                    .frame(height: 8)
                                    .liveCanvasTarget(
                                        id: dividerID,
                                        kind: .divider,
                                        label: L10n.tr("卡片分割线")
                                    )
                            }
                        }
                        row
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, rowPadX * CGFloat(rowOv?.paddingScale ?? 1.0))
                            .padding(.vertical, rowPadY * CGFloat(rowOv?.paddingScale ?? 1.0))
                            .background {
                                if let bgHex = rowOv?.backgroundHex, !bgHex.isEmpty {
                                    if let endHex = rowOv?.backgroundEndHex, !endHex.isEmpty {
                                        RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                                            .fill(LinearGradient(
                                                colors: [
                                                    Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)),
                                                    Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .clear)),
                                                ],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ))
                                    } else {
                                        RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                                            .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)))
                                    }
                                }
                            }
                            .overlay {
                                if let borderHex = rowOv?.borderColorHex, !borderHex.isEmpty {
                                    RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                                        .strokeBorder(
                                            Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: borderHex, fallback: .separatorColor)),
                                            lineWidth: CGFloat(rowOv?.borderWidth ?? 1.0)
                                        )
                                }
                            }
                            .foregroundStyle(rowOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                            .opacity(rowOv?.isHidden == true ? 0.25 : (rowOv?.opacity ?? 1.0))
                            .liveCanvasTarget(
                                id: rowElementID,
                                kind: .cardRow,
                                label: L10n.format("设置行 #%@", String(rowIndex + 1))
                            )
                    }
                }
            }
            if !section.footer.isEmpty {
                VStack(alignment: .leading, spacing: 4) { ForEach(section.footer) { $0 } }
                    .font(OneBoardFontResolver.font(
                        size: 11 * style.fontScale * style.captionScale * (footerOverride?.fontScale ?? 1.0),
                        weight: style.bodyFontWeight.swiftUIWeight,
                        style: style
                    ))
                    .foregroundStyle(footerOverride?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                    .lineSpacing(CGFloat(style.lineSpacing))
                    .padding(.horizontal, 4)
                    .opacity(footerOverride?.isHidden == true ? 0.25 : (footerOverride?.opacity ?? 1.0))
                    .liveCanvasTarget(id: footerElementID, kind: .sectionFooter, label: L10n.tr("辅助说明"))
            }
        }
    }
}

/// 统一渲染设置页、插件页与品牌图标（支持主题 customIcons、iconShape 与 iconTintMode）。
public struct OneBoardCustomIconView: View {
    public let targetID: String?
    public let defaultSymbol: String
    public let defaultColor: Color
    public var size: CGFloat = 22
    public var elementID: String? = nil
    public var canvasLabel: String? = nil

    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID

    public init(
        targetID: String? = nil,
        defaultSymbol: String,
        defaultColor: Color,
        size: CGFloat = 22,
        elementID: String? = nil,
        canvasLabel: String? = nil
    ) {
        self.targetID = targetID
        self.defaultSymbol = defaultSymbol
        self.defaultColor = defaultColor
        self.size = size
        self.elementID = elementID
        self.canvasLabel = canvasLabel
    }

    public var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let resolvedElementID = elementID ?? "icon:\(targetID ?? defaultSymbol)"
        let ov = themeManager.resolvedOverride(elementID: resolvedElementID, role: "icon", pageID: envPageID)
        let customSpec = targetID.flatMap { themeManager.customIcon(for: $0) }
        let scaledSize = size * CGFloat(ov?.fontScale ?? 1.0)
        let resolvedColor: Color = {
            if let hex = ov?.accentHex ?? ov?.backgroundHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            }
            if let hex = customSpec?.colorHex {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            }
            switch style.iconTintMode {
            case .multiColor: return defaultColor
            case .themeAccent: return SettingsPalette.accent
            case .monochrome: return Color.secondary
            }
        }()
        let endColor: Color? = ov?.backgroundEndHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
        }
        let symbolColor: Color? = ov?.textColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .white))
        }
        let borderColor: Color? = ov?.borderColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
        }
        let borderWidth = CGFloat(ov?.borderWidth ?? (borderColor != nil ? 1.0 : 0.0))
        let overrideCorner = ov?.cornerRadius.map { CGFloat($0) }
        let shadowOpacity = ov?.shadowOpacity ?? style.iconShadowOpacity
        let shadowRadius = CGFloat(ov?.shadowRadius ?? (shadowOpacity > 0.005 ? 4 : 0))

        Group {
            if let customSpec {
                switch customSpec.kind {
                case .image:
                    if let nsImg = themeManager.loadAssetImage(relativePath: customSpec.value, themeID: themeManager.effectiveTheme.id) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: scaledSize, height: scaledSize)
                            .clipShape(badgeClipShape(shape: style.iconShape, iconSize: scaledSize, cornerOverride: overrideCorner))
                            .overlay {
                                if let borderColor, borderWidth > 0 {
                                    badgeClipShape(shape: style.iconShape, iconSize: scaledSize, cornerOverride: overrideCorner)
                                        .stroke(borderColor, lineWidth: borderWidth)
                                }
                            }
                    } else {
                        symbolView(symbol: defaultSymbol, color: resolvedColor, endColor: endColor, symbolColor: symbolColor, borderColor: borderColor, borderWidth: borderWidth, iconSize: scaledSize, shape: style.iconShape, tintMode: style.iconTintMode, cornerOverride: overrideCorner)
                    }
                case .emoji:
                    ZStack {
                        badgeBackground(color: resolvedColor.opacity(0.16), endColor: endColor, iconSize: scaledSize, shape: style.iconShape, cornerOverride: overrideCorner)
                        Text(customSpec.value)
                            .font(.system(size: scaledSize * 0.62))
                    }
                    .frame(width: scaledSize, height: scaledSize)
                    .overlay {
                        if let borderColor, borderWidth > 0 {
                            badgeClipShape(shape: style.iconShape, iconSize: scaledSize, cornerOverride: overrideCorner)
                                .stroke(borderColor, lineWidth: borderWidth)
                        }
                    }
                case .sfSymbol:
                    symbolView(symbol: customSpec.value, color: resolvedColor, endColor: endColor, symbolColor: symbolColor, borderColor: borderColor, borderWidth: borderWidth, iconSize: scaledSize, shape: style.iconShape, tintMode: style.iconTintMode, cornerOverride: overrideCorner)
                }
            } else {
                symbolView(symbol: defaultSymbol, color: resolvedColor, endColor: endColor, symbolColor: symbolColor, borderColor: borderColor, borderWidth: borderWidth, iconSize: scaledSize, shape: style.iconShape, tintMode: style.iconTintMode, cornerOverride: overrideCorner)
            }
        }
        .accessibilityHidden(true)
        .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        .shadow(
            color: Color.black.opacity(shadowOpacity),
            radius: shadowOpacity > 0.005 ? shadowRadius : 0,
            y: shadowOpacity > 0.005 ? 1.5 : 0
        )
        .liveCanvasTarget(id: resolvedElementID, kind: .icon, label: canvasLabel ?? L10n.tr("图标"))
    }

    @ViewBuilder
    private func symbolView(
        symbol: String,
        color: Color,
        endColor: Color?,
        symbolColor: Color?,
        borderColor: Color?,
        borderWidth: CGFloat,
        iconSize: CGFloat,
        shape: OneBoardIconShape,
        tintMode: OneBoardIconTintMode,
        cornerOverride: CGFloat? = nil
    ) -> some View {
        if shape == .plainGlyph || tintMode == .monochrome {
            Image(systemName: symbol)
                .font(.system(size: iconSize * 0.64, weight: .medium))
                .foregroundStyle(symbolColor ?? (tintMode == .monochrome ? Color.secondary : color))
                .frame(width: iconSize, height: iconSize)
        } else {
            ZStack {
                badgeBackground(color: color, endColor: endColor, iconSize: iconSize, shape: shape, cornerOverride: cornerOverride)
                Image(systemName: symbol)
                    .font(.system(size: iconSize * 0.5, weight: .semibold))
                    .foregroundStyle(symbolColor ?? .white)
            }
            .frame(width: iconSize, height: iconSize)
            .overlay {
                if let borderColor, borderWidth > 0 {
                    badgeClipShape(shape: shape, iconSize: iconSize, cornerOverride: cornerOverride)
                        .stroke(borderColor, lineWidth: borderWidth)
                }
            }
        }
    }

    @ViewBuilder
    private func badgeBackground(color: Color, endColor: Color?, iconSize: CGFloat, shape: OneBoardIconShape, cornerOverride: CGFloat? = nil) -> some View {
        let ratio = CGFloat(OneBoardThemeManager.currentSnapshot().style.iconCornerRatio)
        let fillShape: AnyShape = {
            if let cornerOverride {
                return AnyShape(RoundedRectangle(cornerRadius: cornerOverride, style: .continuous))
            }
            switch shape {
            case .roundedSquare:
                return AnyShape(RoundedRectangle(cornerRadius: iconSize * ratio, style: .continuous))
            case .circle:
                return AnyShape(Circle())
            case .plainGlyph:
                return AnyShape(RoundedRectangle(cornerRadius: 0))
            }
        }()
        if shape == .plainGlyph && cornerOverride == nil {
            Color.clear
        } else if let endColor {
            fillShape.fill(
                LinearGradient(colors: [color, endColor], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        } else {
            fillShape.fill(color)
        }
    }

    private func badgeClipShape(shape: OneBoardIconShape, iconSize: CGFloat, cornerOverride: CGFloat? = nil) -> AnyShape {
        let ratio = CGFloat(OneBoardThemeManager.currentSnapshot().style.iconCornerRatio)
        if let cornerOverride {
            return AnyShape(RoundedRectangle(cornerRadius: cornerOverride, style: .continuous))
        }
        switch shape {
        case .circle:
            return AnyShape(Circle())
        case .roundedSquare, .plainGlyph:
            return AnyShape(RoundedRectangle(cornerRadius: iconSize * ratio, style: .continuous))
        }
    }
}

public struct SettingsBadgeIcon: View {
    public let symbol: String
    public let color: Color
    public var size: CGFloat = 22
    public var targetID: String? = nil
    public var elementID: String? = nil
    public var canvasLabel: String? = nil

    public init(symbol: String, color: Color, size: CGFloat = 22, targetID: String? = nil, elementID: String? = nil, canvasLabel: String? = nil) {
        self.symbol = symbol
        self.color = color
        self.size = size
        self.targetID = targetID
        self.elementID = elementID
        self.canvasLabel = canvasLabel
    }

    public var body: some View {
        OneBoardCustomIconView(
            targetID: targetID,
            defaultSymbol: symbol,
            defaultColor: color,
            size: size,
            elementID: elementID,
            canvasLabel: canvasLabel
        )
    }
}

public struct SettingsActionStyle: ButtonStyle {
    public var prominent = false
    public var elementID: String? = nil
    @Environment(\.isEnabled) private var enabled
    public init(prominent: Bool = false, elementID: String? = nil) {
        self.prominent = prominent
        self.elementID = elementID
    }
    public func makeBody(configuration: Configuration) -> some View {
        Action(configuration: configuration, prominent: prominent, elementID: elementID, enabled: enabled)
    }

    private struct Action: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let elementID: String?
        let enabled: Bool
        @State private var hovered = false
        @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
        @ObservedObject private var themeManager = OneBoardThemeManager.shared
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.liveCanvasPageID) private var envPageID
        @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting

        var body: some View {
            let _ = themeManager.revision
            let style = themeManager.resolvedStyle
            let role = prominent ? "primaryButton" : "secondaryButton"
            let resolvedTargetID = elementID ?? (prominent ? "control:primaryButton:\(autoID)" : "control:secondaryButton:\(autoID)")
            let ov = themeManager.resolvedOverride(elementID: resolvedTargetID, role: role, pageID: envPageID)
            let buttonStyle = style.buttonStyle
            let buttonShape = style.buttonShape
            let buttonSize = style.buttonSize
            let cornerRadius: CGFloat = CGFloat(ov?.cornerRadius ?? (buttonStyle == .pill ? 999 : (style.buttonCornerRadius ?? Double(buttonShape.cornerRadius))))
            let baseAccent = SettingsPalette.resolved(
                \.accent,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
            )
            let accentColor = ov?.accentHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? baseAccent
            let onAccentColor = SettingsPalette.resolved(
                \.onAccent,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? .black : .white
            )
            let hoverColor = SettingsPalette.resolved(
                \.hover,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)
            )

            let fgColor: Color = {
                if let textHex = ov?.textColorHex, !textHex.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: textHex, fallback: .labelColor))
                }
                guard prominent else { return SettingsPalette.ink }
                switch buttonStyle {
                case .filled, .pill: return onAccentColor
                case .soft, .outlined: return accentColor
                }
            }()

            let bgColor: Color = {
                if let ovBg = ov?.backgroundHex, !ovBg.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovBg, fallback: .controlBackgroundColor))
                }
                guard prominent else {
                    if let secBg = style.secondaryButtonBgHex, !secBg.isEmpty {
                        return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: secBg, fallback: .controlBackgroundColor))
                    }
                    return hoverColor
                }
                switch buttonStyle {
                case .filled, .pill: return accentColor
                case .soft: return accentColor.opacity(hovered ? 0.20 : 0.14)
                case .outlined: return hovered ? accentColor.opacity(0.08) : .clear
                }
            }()
            let bgEndColor = ov?.backgroundEndHex.flatMap {
                $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
            }

            let borderWidth = CGFloat(ov?.borderWidth ?? style.buttonBorderWidth)
            let borderColor: Color = {
                if let ovBorder = ov?.borderColorHex, !ovBorder.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovBorder, fallback: .separatorColor))
                }
                if prominent && buttonStyle == .outlined {
                    return accentColor.opacity(hovered ? 0.85 : 0.65)
                }
                if !prominent, let secBorder = style.secondaryButtonBorderHex, !secBorder.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: secBorder, fallback: .separatorColor))
                }
                return hovered && enabled ? accentColor.opacity(0.45) : .clear
            }()
            let shadowOpacity = ov?.shadowOpacity ?? style.buttonShadowOpacity
            let shadowRadius = CGFloat(ov?.shadowRadius ?? (shadowOpacity > 0.005 ? 6 : 0))
            let fontSize = (buttonSize.fontSize + CGFloat(style.buttonFontSizeOffset)) * CGFloat(ov?.fontScale ?? 1.0)
            let isHidden = ov?.isHidden ?? false

            let btn = configuration.label
                .font(OneBoardFontResolver.font(size: fontSize, weight: style.buttonFontWeightBold ? .bold : .medium, style: style))
                .padding(.horizontal, buttonSize.horizontalPadding * CGFloat(ov?.paddingScale ?? 1.0))
                .frame(minHeight: buttonSize.minHeight)
                .foregroundStyle(fgColor)
                .background {
                    if let bgEndColor {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(LinearGradient(colors: [bgColor, bgEndColor], startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(bgColor)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth)
                )
                .shadow(
                    color: (prominent ? accentColor : Color.black).opacity(shadowOpacity),
                    radius: shadowOpacity > 0.005 ? shadowRadius : 0,
                    y: shadowOpacity > 0.005 ? 2 : 0
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .liveCanvasTarget(
                    id: resolvedTargetID,
                    kind: prominent ? .primaryButton : .secondaryButton,
                    label: prominent ? L10n.tr("主要按钮") : L10n.tr("次要按钮")
                )
                .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(isHidden ? (isSelecting ? 0.25 : 0.0) : (enabled ? (configuration.isPressed ? 0.78 : (ov?.opacity ?? 1.0)) : 0.4))
                .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.78), value: configuration.isPressed)
                .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
                .onHover { hovered = $0 }

            if isHidden && !isSelecting {
                btn.hidden().frame(width: 0, height: 0).clipped()
            } else {
                btn
            }
        }
    }
}

public struct WorkspaceNavigationItem: View {
    public let title: String
    public let icon: String
    public var iconColor: Color? = nil
    public var targetID: String? = nil
    public let selected: Bool
    public var namespace: Namespace.ID? = nil
    public let action: () -> Void
    @State private var hovered = false
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    private let compact: Bool
    public init(title: String, icon: String, iconColor: Color? = nil, targetID: String? = nil, selected: Bool, namespace: Namespace.ID? = nil, compact: Bool = false, action: @escaping () -> Void) {
        self.compact = compact
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.targetID = targetID
        self.selected = selected
        self.namespace = namespace
        self.action = action
    }
    public var body: some View {
        let _ = themeManager.revision
        let effective = themeManager.effectiveTheme
        let sidebar = effective.sidebar
        let style = effective.style
        let itemElementID = "sidebar:item:\(targetID ?? title)"
        let itemIconID = "sidebar:icon:\(targetID ?? title)"
        let itemTitleID = "sidebar:item:title:\(targetID ?? title)"
        let ov = themeManager.resolvedOverride(elementID: itemElementID, role: "sidebarItem", pageID: "sidebar")
        let iconOv = themeManager.resolvedOverride(elementID: itemIconID, role: "icon", pageID: "sidebar")
        let titleOv = themeManager.resolvedOverride(elementID: itemTitleID, role: "bodyText", pageID: "sidebar")
        let hasCustomIcon = targetID.flatMap { themeManager.customIcon(for: $0) } != nil
        let defaultAccent = SettingsPalette.resolved(
            \.accent,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
        )
        let activeAccent: Color = {
            if let ovAccent = ov?.accentHex, !ovAccent.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovAccent, fallback: .systemBlue))
            }
            if sidebar.useIndependentStyle,
               let hex = colorScheme == .dark ? sidebar.darkActiveAccentHex : sidebar.lightActiveAccentHex,
               !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            }
            return defaultAccent
        }()
        let baseTextColor: Color = {
            if let ovText = ov?.textColorHex, !ovText.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovText, fallback: .labelColor))
            }
            if sidebar.useIndependentStyle,
               let hex = colorScheme == .dark ? sidebar.darkTextHex : sidebar.lightTextHex,
               !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .white))
            }
            return SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme)
        }()
        let isIndependent = sidebar.useIndependentStyle
        let activeStyle = sidebar.activeItemStyle
        let itemRadius = CGFloat(ov?.cornerRadius ?? sidebar.itemCornerRadius)
        let iconSize = CGFloat(sidebar.itemIconSize)
        let fontSize = CGFloat(sidebar.itemFontSize) * CGFloat(style.fontScale) * CGFloat(ov?.fontScale ?? 1.0) * CGFloat(titleOv?.fontScale ?? 1.0)
        let vertPad = compact ? (4 * CGFloat(ov?.paddingScale ?? 1.0)) : CGFloat(sidebar.itemVerticalPadding) * CGFloat(ov?.paddingScale ?? 1.0)
        let itemBorderColor = ov?.borderColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
        }
        let itemBorderWidth = CGFloat(ov?.borderWidth ?? (itemBorderColor != nil ? 1.0 : 0.0))
        let itemShadowOpacity = ov?.shadowOpacity ?? 0.0
        let itemShadowRadius = CGFloat(ov?.shadowRadius ?? (itemShadowOpacity > 0.005 ? 6 : 0))

        let fgColor: Color = {
            if let ovText = ov?.textColorHex, !ovText.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovText, fallback: .labelColor))
            }
            if selected {
                if activeStyle == .accentSolid {
                    return isIndependent ? Color.black.opacity(0.88) : SettingsPalette.resolved(\.onAccent, colorScheme: colorScheme, fallback: .white)
                }
                return isIndependent ? baseTextColor : activeAccent
            }
            if isIndependent {
                return baseTextColor.opacity(hovered ? 0.96 : 0.82)
            }
            return hovered ? baseTextColor : SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme)
        }()
        let titleColor = titleOv?.textColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor))
        } ?? fgColor

        Button(action: action) {
            HStack(spacing: 9) {
                if hasCustomIcon || iconColor != nil {
                    OneBoardCustomIconView(
                        targetID: targetID,
                        defaultSymbol: icon,
                        defaultColor: iconColor ?? activeAccent,
                        size: iconSize,
                        elementID: itemIconID,
                        canvasLabel: "\(L10n.tr(title)) · \(L10n.tr("图标"))"
                    )
                    .scaleEffect(hovered && !reduceMotion ? 1.06 : 1)
                } else {
                    let glyphSize = max(12, iconSize * 0.68) * CGFloat(iconOv?.fontScale ?? 1.0)
                    Image(systemName: icon)
                        .accessibilityHidden(true)
                        .font(.system(size: glyphSize, weight: .medium))
                        .foregroundStyle((iconOv?.accentHex ?? iconOv?.textColorHex).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? fgColor)
                        .frame(width: iconSize * CGFloat(iconOv?.fontScale ?? 1.0))
                        .opacity(iconOv?.isHidden == true ? 0.25 : (iconOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: itemIconID, kind: .icon, label: "\(L10n.tr(title)) · \(L10n.tr("图标"))")
                }
                Text(L10n.tr(title))
                    .font(OneBoardFontResolver.font(size: fontSize, weight: selected ? .semibold : .medium, style: style))
                    .foregroundStyle(titleColor)
                    .opacity(titleOv?.isHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .help(L10n.tr(title))
                    .liveCanvasTarget(id: itemTitleID, kind: .bodyText, label: "\(L10n.tr(title)) · \(L10n.tr("文字"))")
                Spacer(minLength: 0)
                Circle()
                    .fill(activeStyle == .accentSolid && isIndependent ? Color.black.opacity(0.65) : activeAccent)
                    .frame(width: 5, height: 5)
                    .scaleEffect(selected ? 1 : 0.4)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(fgColor)
            .padding(.horizontal, 10 * CGFloat(ov?.paddingScale ?? 1.0))
            .padding(.vertical, vertPad)
            .background {
                if let ovBg = ov?.backgroundHex, !ovBg.isEmpty {
                    let startC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovBg, fallback: .clear))
                    if let endHex = ov?.backgroundEndHex, !endHex.isEmpty {
                        let endC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .clear))
                        RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                            .fill(LinearGradient(colors: [startC, endC], startPoint: .leading, endPoint: .trailing))
                    } else {
                        RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                            .fill(startC)
                    }
                } else if selected {
                    Group {
                        switch activeStyle {
                        case .softPill:
                            RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                                .fill(isIndependent ? Color.white.opacity(0.22) : activeAccent.opacity(0.11))
                        case .accentSolid:
                            RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                                .fill(activeAccent)
                        case .leftBar:
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                                    .fill(isIndependent ? Color.white.opacity(0.16) : activeAccent.opacity(0.09))
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(activeAccent)
                                    .frame(width: 3.5)
                                    .padding(.vertical, 6)
                                    .padding(.leading, 2)
                            }
                        case .glow:
                            RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                                .fill(isIndependent ? Color.white.opacity(0.18) : activeAccent.opacity(0.12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                                        .strokeBorder(activeAccent.opacity(0.75), lineWidth: 1.2)
                                )
                                .shadow(color: activeAccent.opacity(0.28), radius: 6, y: 1)
                        }
                    }
                    .modifier(OptionalMatchedGeometry(id: "settings.sidebar.selection", namespace: namespace))
                } else {
                    RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                        .fill((isIndependent ? Color.white : Color.primary).opacity(hovered ? (isIndependent ? 0.12 : 0.045) : 0))
                }
            }
            .overlay {
                if let itemBorderColor, itemBorderWidth > 0 {
                    RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                        .strokeBorder(itemBorderColor, lineWidth: itemBorderWidth)
                }
            }
            .shadow(
                color: Color.black.opacity(itemShadowOpacity),
                radius: itemShadowOpacity > 0.005 ? itemShadowRadius : 0,
                y: itemShadowOpacity > 0.005 ? 2 : 0
            )
            .contentShape(RoundedRectangle(cornerRadius: itemRadius))
            .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        }
        .buttonStyle(.plain)
        .liveCanvasTarget(id: itemElementID, kind: .sidebarItem, label: L10n.tr(title))
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct OptionalMatchedGeometry: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

public struct SettingsEditorGroupStyle: GroupBoxStyle {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let ov = themeManager.resolvedOverride(role: "sectionHeader", pageID: envPageID)
        VStack(alignment: .leading, spacing: 10) {
            configuration.label
                .font(OneBoardFontResolver.font(
                    size: 12 * style.fontScale * style.sectionHeaderScale * (ov?.fontScale ?? 1.0),
                    weight: style.headingWeightBold ? .bold : .semibold,
                    style: style
                ))
                .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                .padding(.horizontal, 4)
                .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
                .liveCanvasTarget(id: "sectionHeader:\(envPageID):group", kind: .sectionHeader, label: L10n.tr("分组标题"))
            SettingsCard { configuration.content.padding(18) }
        }
    }
}


public struct SettingsToggleStyle: ToggleStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        ToggleBody(configuration: configuration)
    }

    private struct ToggleBody: View {
        let configuration: ToggleStyleConfiguration
        @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
        @ObservedObject private var themeManager = OneBoardThemeManager.shared
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.liveCanvasPageID) private var envPageID

        var body: some View {
            let _ = themeManager.revision
            let style = themeManager.resolvedStyle
            let targetID = "control:toggle:\(envPageID):\(autoID)"
            let labelID = "label:toggle:\(envPageID):\(autoID)"
            let ov = themeManager.resolvedOverride(elementID: targetID, role: "toggle", pageID: envPageID)
            let labelOv = themeManager.resolvedOverride(elementID: labelID, role: "bodyText", pageID: envPageID)
            let toggleAccent: Color = {
                if let hex = ov?.accentHex, !hex.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
                }
                if let hex = style.toggleAccentHex, !hex.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
                }
                return SettingsPalette.resolved(
                    \.accent,
                    colorScheme: colorScheme,
                    fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
                )
            }()
            HStack {
                configuration.label.accessibilityHidden(true)
                    .font(OneBoardFontResolver.font(size: 13 * style.fontScale * (labelOv?.fontScale ?? 1.0), weight: .medium, style: style))
                    .foregroundStyle((labelOv?.textColorHex ?? ov?.textColorHex).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                    .opacity(labelOv?.isHidden == true ? 0.25 : (labelOv?.opacity ?? 1.0))
                    .liveCanvasTarget(id: labelID, kind: .bodyText, label: L10n.tr("设置项标签"))
                Spacer()
                Toggle(isOn: configuration.$isOn) { configuration.label }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(toggleAccent)
                    .scaleEffect(CGFloat(style.toggleScale))
                    .liveCanvasTarget(id: targetID, kind: .toggle, label: L10n.tr("开关控件"))
            }
            .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        }
    }
}

public struct SettingsFieldStyle: LabeledContentStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        FieldBody(configuration: configuration)
    }

    private struct FieldBody: View {
        let configuration: LabeledContentStyleConfiguration
        @State private var autoLabelID = String(UUID().uuidString.prefix(6)).lowercased()
        @ObservedObject private var themeManager = OneBoardThemeManager.shared
        @Environment(\.liveCanvasPageID) private var envPageID

        var body: some View {
            let _ = themeManager.revision
            let style = themeManager.resolvedStyle
            let labelID = "label:\(envPageID):\(autoLabelID)"
            let ov = themeManager.resolvedOverride(elementID: labelID, role: "bodyText", pageID: envPageID)
            HStack(alignment: .center, spacing: 24) {
                configuration.label
                    .font(OneBoardFontResolver.font(size: 13 * style.fontScale * (ov?.fontScale ?? 1.0), weight: .medium, style: style))
                    .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                    .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
                    .liveCanvasTarget(id: labelID, kind: .bodyText, label: L10n.tr("设置项标签"))
                Spacer(minLength: 20)
                configuration.content.foregroundStyle(.secondary)
            }
        }
    }
}

/// 设置页和工具箱共用品牌区，支持自定义 `app.brand` 图标。
public struct WorkspaceSidebarBrand: View {
    @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting
    @Environment(\.liveCanvasPageID) private var envPageID

    public init() {}

    private static var appIconImage: NSImage? {
        if let appIcon = NSApp?.applicationIconImage,
           Bundle.main.bundleURL.pathExtension == "app" {
            return appIcon
        }
        if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: icnsURL) {
            return img
        }
        let cwdIcon = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("OneBoard/Resources/AppIcon.icns")
        if FileManager.default.fileExists(atPath: cwdIcon.path),
           let img = NSImage(contentsOf: cwdIcon) {
            return img
        }
        return nil
    }

    public var body: some View {
        let _ = themeManager.revision
        let sidebar = themeManager.effectiveTheme.sidebar
        let style = themeManager.resolvedStyle
        let ov = themeManager.resolvedOverride(elementID: "sidebar:brand", role: "brandHeader", pageID: "sidebar")
        let iconOv = themeManager.resolvedOverride(elementID: "sidebar:brand:icon", role: "icon", pageID: "sidebar")
        let titleOv = themeManager.resolvedOverride(elementID: "sidebar:brand:title", role: "cardTitle", pageID: "sidebar")
        let baseIconSize = CGFloat(sidebar.brandIconSize)
        let scaledIconSize = baseIconSize * CGFloat(iconOv?.fontScale ?? 1.0)
        let iconCorner = CGFloat(iconOv?.cornerRadius ?? Double(scaledIconSize * CGFloat(style.iconCornerRatio)))
        let iconBorderColor = iconOv?.borderColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
        }
        let iconBorderWidth = CGFloat(iconOv?.borderWidth ?? (iconBorderColor != nil ? 1.0 : 0.0))
        let iconShadowOpacity = iconOv?.shadowOpacity ?? style.iconShadowOpacity
        let iconShadowRadius = CGFloat(iconOv?.shadowRadius ?? (iconShadowOpacity > 0.005 ? 4 : 0))
        let titleText = sidebar.brandTitle ?? "OneBoard"
        let brandTextColor: Color = {
            if let titleTextHex = titleOv?.textColorHex, !titleTextHex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: titleTextHex, fallback: .labelColor))
            }
            if let ovText = ov?.textColorHex, !ovText.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovText, fallback: .labelColor))
            }
            if sidebar.useIndependentStyle,
               let hex = colorScheme == .dark ? sidebar.darkTextHex : sidebar.lightTextHex,
               !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .white))
            }
            return SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme)
        }()
        let brandRadius = CGFloat(ov?.cornerRadius ?? 0)
        let brandBorderColor = ov?.borderColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
        }
        let brandBorderWidth = CGFloat(ov?.borderWidth ?? (brandBorderColor != nil ? 1.0 : 0.0))
        let brandShadowOpacity = ov?.shadowOpacity ?? 0.0
        let brandShadowRadius = CGFloat(ov?.shadowRadius ?? (brandShadowOpacity > 0.005 ? 6 : 0))
        let titleBgColor = titleOv?.backgroundHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear))
        }
        let titleCorner = CGFloat(titleOv?.cornerRadius ?? 0)
        let padScale = CGFloat(ov?.paddingScale ?? 1.0)

        if sidebar.showBrandHeader || isSelecting {
            HStack(spacing: 10) {
                if themeManager.customIcon(for: "app.brand") != nil {
                    OneBoardCustomIconView(
                        targetID: "app.brand",
                        defaultSymbol: "square.stack.3d.up.fill",
                        defaultColor: SettingsPalette.accent,
                        size: baseIconSize,
                        elementID: "sidebar:brand:icon",
                        canvasLabel: L10n.tr("品牌图标")
                    )
                } else if let icon = Self.appIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: scaledIconSize, height: scaledIconSize)
                        .clipShape(RoundedRectangle(cornerRadius: iconCorner, style: .continuous))
                        .overlay {
                            if let iconBorderColor, iconBorderWidth > 0 {
                                RoundedRectangle(cornerRadius: iconCorner, style: .continuous)
                                    .strokeBorder(iconBorderColor, lineWidth: iconBorderWidth)
                            }
                        }
                        .shadow(
                            color: Color.black.opacity(iconShadowOpacity),
                            radius: iconShadowOpacity > 0.005 ? iconShadowRadius : 0,
                            y: iconShadowOpacity > 0.005 ? 1.5 : 0
                        )
                        .opacity(iconOv?.isHidden == true ? 0.25 : (iconOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: "sidebar:brand:icon", kind: .icon, label: L10n.tr("品牌图标"))
                } else {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: scaledIconSize * 0.5))
                        .foregroundStyle(iconOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .white)) } ?? SettingsPalette.onAccent)
                        .frame(width: scaledIconSize, height: scaledIconSize)
                        .background(
                            (iconOv?.accentHex ?? iconOv?.backgroundHex).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? SettingsPalette.accent,
                            in: RoundedRectangle(cornerRadius: iconCorner, style: .continuous)
                        )
                        .overlay {
                            if let iconBorderColor, iconBorderWidth > 0 {
                                RoundedRectangle(cornerRadius: iconCorner, style: .continuous)
                                    .strokeBorder(iconBorderColor, lineWidth: iconBorderWidth)
                            }
                        }
                        .shadow(
                            color: Color.black.opacity(iconShadowOpacity),
                            radius: iconShadowOpacity > 0.005 ? iconShadowRadius : 0,
                            y: iconShadowOpacity > 0.005 ? 1.5 : 0
                        )
                        .opacity(iconOv?.isHidden == true ? 0.25 : (iconOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: "sidebar:brand:icon", kind: .icon, label: L10n.tr("品牌图标"))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(titleText)
                        .font(OneBoardFontResolver.font(size: 18 * CGFloat(ov?.fontScale ?? 1.0) * CGFloat(titleOv?.fontScale ?? 1.0), weight: .bold, style: style))
                        .foregroundStyle(brandTextColor)
                        .padding(.horizontal, titleBgColor != nil ? 4 * CGFloat(titleOv?.paddingScale ?? 1.0) : 0)
                        .padding(.vertical, titleBgColor != nil ? 2 * CGFloat(titleOv?.paddingScale ?? 1.0) : 0)
                        .background {
                            if let titleBgColor {
                                RoundedRectangle(cornerRadius: titleCorner, style: .continuous)
                                    .fill(titleBgColor)
                            }
                        }
                        .opacity(titleOv?.isHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: "sidebar:brand:title", kind: .cardTitle, label: L10n.tr("品牌文字"))
                }
            }
            .padding(.horizontal, 12 * padScale)
            .padding(.vertical, (ov?.backgroundHex != nil || brandBorderWidth > 0) ? 6 * padScale : 0)
            .background {
                if let bgHex = ov?.backgroundHex, !bgHex.isEmpty {
                    let startC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear))
                    if let endHex = ov?.backgroundEndHex, !endHex.isEmpty {
                        let endC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .clear))
                        RoundedRectangle(cornerRadius: brandRadius, style: .continuous)
                            .fill(LinearGradient(colors: [startC, endC], startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else {
                        RoundedRectangle(cornerRadius: brandRadius, style: .continuous)
                            .fill(startC)
                    }
                }
            }
            .overlay {
                if let brandBorderColor, brandBorderWidth > 0 {
                    RoundedRectangle(cornerRadius: brandRadius, style: .continuous)
                        .strokeBorder(brandBorderColor, lineWidth: brandBorderWidth)
                }
            }
            .shadow(
                color: Color.black.opacity(brandShadowOpacity),
                radius: brandShadowOpacity > 0.005 ? brandShadowRadius : 0,
                y: brandShadowOpacity > 0.005 ? 2 : 0
            )
            .opacity(sidebar.showBrandHeader ? (ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0)) : 0.3)
            .padding(.bottom, 22)
            .liveCanvasTarget(id: "sidebar:brand", kind: .brandHeader, label: L10n.tr("品牌区"))
        }
    }
}

/// 在窗口角落或侧栏底部渲染主题装饰贴图挂件（强制鼠标透传，绝不遮挡交互）。
public struct SettingsMascotOverlay: View {
    public let targetPlacement: OneBoardMascotPlacement?
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    public init(targetPlacement: OneBoardMascotPlacement? = nil) {
        self.targetPlacement = targetPlacement
    }

    public var body: some View {
        let _ = themeManager.revision
        let effective = themeManager.effectiveTheme
        let bg = effective.background
        if let relPath = bg.mascotRelativePath,
           let nsImage = themeManager.loadAssetImage(relativePath: relPath, themeID: effective.id) {
            let matches: Bool = {
                if let targetPlacement {
                    return bg.mascotPlacement == targetPlacement
                }
                return bg.mascotPlacement != .sidebarBottom
            }()
            if matches {
                let alignment: Alignment = {
                    switch bg.mascotPlacement {
                    case .bottomRight: return .bottomTrailing
                    case .bottomLeft: return .bottomLeading
                    case .topRight: return .topTrailing
                    case .sidebarBottom: return .bottom
                    }
                }()
                Color.clear
                    .overlay(alignment: alignment) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: CGFloat(bg.mascotSize), maxHeight: CGFloat(bg.mascotSize))
                            .opacity(bg.mascotOpacity)
                            .padding(.horizontal, CGFloat(max(0, bg.mascotOffsetX)))
                            .padding(.vertical, CGFloat(max(0, bg.mascotOffsetY)))
                    }
                    .allowsHitTesting(false)
            }
        }
    }
}

public struct SettingsPickerOption<Value: Hashable>: Identifiable {
    public let value: Value
    public let label: String
    public var id: Value { value }
    public init(_ value: Value, _ label: String) {
        self.value = value
        self.label = label
    }
}

/// 统一下拉选择框：纯 SwiftUI 触发框（30pt 高、8pt 圆角、中性底色细边框、悬停高亮）+ 原生 NSMenu 精确弹出。
public struct SettingsDropdownPicker<Value: Hashable>: View {
    public var title: String? = nil
    @Binding public var selection: Value
    public let options: [SettingsPickerOption<Value>]
    public var width: CGFloat? = 180
    public var compact: Bool = false

    @State private var hovered = false
    @State private var anchorView: NSView?
    @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.liveCanvasPageID) private var envPageID

    public init(title: String? = nil, selection: Binding<Value>, options: [SettingsPickerOption<Value>], width: CGFloat? = 180, compact: Bool = false) {
        self.title = title
        self._selection = selection
        self.options = options
        self.width = width
        self.compact = compact
    }

    private var selectedLabel: String {
        options.first(where: { $0.value == selection })?.label ?? options.first?.label ?? ""
    }

    public var body: some View {
        if let title {
            LabeledContent(title) { trigger }
        } else {
            trigger
        }
    }

    private var trigger: some View {
        let _ = themeManager.revision
        let targetID = "control:dropdown:\(envPageID):\(title ?? autoID)"
        let ov = themeManager.resolvedOverride(elementID: targetID, role: "dropdown", pageID: envPageID)
        let baseAccent = SettingsPalette.resolved(
            \.accent,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
        )
        let accentColor = ov?.accentHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? baseAccent
        let style = themeManager.resolvedStyle
        let dropdownRadius = CGFloat(ov?.cornerRadius ?? style.dropdownCornerRadius ?? Double(InterfaceMetrics.controlRadius))
        let surfaceColor = ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .controlBackgroundColor)) }
            ?? SettingsPalette.resolvedDropdownBackground(colorScheme: colorScheme)
        let borderColor = ov?.borderColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor)) }
            ?? SettingsPalette.resolvedDropdownBorder(colorScheme: colorScheme)
        let borderWidth = CGFloat(ov?.borderWidth ?? 1.0)
        let hoverColor = SettingsPalette.resolved(
            \.hover,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)
        )
        let textColor = ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) }
            ?? (enabled ? SettingsPalette.ink : SettingsPalette.muted)
        let fontSize = (compact ? 11.5 : 12.0) * CGFloat(ov?.fontScale ?? 1.0)
        let hPad = (compact ? 9.0 : 10.0) * CGFloat(ov?.paddingScale ?? 1.0)

        return Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(OneBoardFontResolver.font(size: fontSize, weight: .medium, style: style))
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                if width != nil {
                    Spacer(minLength: 4)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, hPad)
            .frame(minWidth: width, minHeight: compact ? 26 : InterfaceMetrics.controlHeight, alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
            .background(
                hovered && enabled ? hoverColor : surfaceColor,
                in: RoundedRectangle(cornerRadius: dropdownRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: dropdownRadius, style: .continuous)
                    .strokeBorder(borderWidth > 0 ? (hovered && enabled ? accentColor.opacity(0.45) : borderColor) : .clear, lineWidth: borderWidth)
            )
            .contentShape(RoundedRectangle(cornerRadius: dropdownRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .liveCanvasTarget(id: targetID, kind: .dropdown, label: L10n.tr("下拉选择框"))
        .background(DropdownMenuAnchor { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .opacity(ov?.isHidden == true ? 0.25 : (enabled ? (ov?.opacity ?? 1.0) : 0.45))
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
    }

    private func showMenu() {
        guard enabled, let anchor = anchorView, !options.isEmpty else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.minimumWidth = max(anchor.bounds.width, 110)

        let target = DropdownMenuTarget { index in
            guard options.indices.contains(index) else { return }
            selection = options[index].value
        }

        for (index, option) in options.enumerated() {
            let item = NSMenuItem(title: option.label, action: #selector(DropdownMenuTarget.pick(_:)), keyEquivalent: "")
            item.target = target
            item.tag = index
            item.state = option.value == selection ? .on : .off
            item.isEnabled = true
            menu.addItem(item)
        }

        _ = withExtendedLifetime(target) {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: anchor)
        }
    }
}

private struct DropdownMenuAnchor: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        onResolve(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        onResolve(nsView)
    }
}

@MainActor
private final class DropdownMenuTarget: NSObject {
    let onSelect: (Int) -> Void

    init(onSelect: @escaping (Int) -> Void) {
        self.onSelect = onSelect
    }

    @objc func pick(_ sender: NSMenuItem) {
        onSelect(sender.tag)
    }
}

/// 统一分段选择框：紧凑外框 + 复用 FeatureSelectionStyle 浅强调色选中态。
public struct SettingsSegmentedPicker<Value: Hashable>: View {
    public var title: String? = nil
    @Binding public var selection: Value
    public let options: [SettingsPickerOption<Value>]
    public var compact: Bool = false
    @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting
    @Environment(\.liveCanvasPageID) private var envPageID

    public init(title: String? = nil, selection: Binding<Value>, options: [SettingsPickerOption<Value>], compact: Bool = false) {
        self.title = title
        self._selection = selection
        self.options = options
        self.compact = compact
    }

    public var body: some View {
        if let title {
            LabeledContent(title) { control }
        } else {
            control
        }
    }

    private var control: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let targetID = "control:segmented:\(envPageID):\(title ?? autoID)"
        let ov = themeManager.resolvedOverride(elementID: targetID, role: "segmented", pageID: envPageID)
        let trackColor = ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) }
            ?? SettingsPalette.resolvedSegmentedTrack(colorScheme: colorScheme)
        let borderColor = ov?.borderColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor)) }
            ?? SettingsPalette.resolved(
                \.border,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.09)
            )
        let borderWidth = CGFloat(ov?.borderWidth ?? 1.0)
        let segmentedAccent = ov?.accentHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) }
            ?? SettingsPalette.resolvedSegmentedAccent(colorScheme: colorScheme)
        let selectedTextColor = ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) }
            ?? SettingsPalette.resolvedSegmentedSelectedText(colorScheme: colorScheme)
        let itemRadius = CGFloat(ov?.cornerRadius ?? style.segmentedCornerRadius ?? Double(InterfaceMetrics.controlRadius))
        let fontSize = (compact ? 11.5 : 12.0) * CGFloat(ov?.fontScale ?? 1.0)

        return HStack(spacing: 3) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(OneBoardFontResolver.font(size: fontSize, weight: selection == option.value ? .semibold : .medium, style: style))
                        .lineLimit(1)
                }
                .buttonStyle(FeatureSelectionStyle(
                    selected: selection == option.value,
                    horizontalPadding: (compact ? 8 : 11) * CGFloat(ov?.paddingScale ?? 1.0),
                    accentOverride: segmentedAccent,
                    selectedTextColorOverride: selectedTextColor,
                    cornerRadiusOverride: itemRadius
                ))
            }
        }
        .padding(3)
        .background(
            trackColor,
            in: RoundedRectangle(cornerRadius: itemRadius + 3, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: itemRadius + 3, style: .continuous)
                .strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth)
        )
        .opacity(ov?.isHidden == true ? (isSelecting ? 0.25 : 0.0) : (ov?.opacity ?? 1.0))
        .fixedSize(horizontal: true, vertical: true)
        .liveCanvasTarget(id: targetID, kind: .segmented, label: L10n.tr("分段选择器"))
    }
}
