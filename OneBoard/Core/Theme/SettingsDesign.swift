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
}

public enum LiveCanvasElementKind: String, Hashable, Sendable {
    case windowBackground
    case sidebarContainer
    case sidebarSearch
    case sidebarItem
    case pageHeader
    case sectionHeader
    case settingsCard
    case control
    case icon

    public var localizedTitle: String {
        switch self {
        case .windowBackground: return L10n.tr("窗口背景")
        case .sidebarContainer: return L10n.tr("侧栏容器")
        case .sidebarSearch: return L10n.tr("侧栏搜索框")
        case .sidebarItem: return L10n.tr("侧栏导航项")
        case .pageHeader: return L10n.tr("页眉标题")
        case .sectionHeader: return L10n.tr("分组标题")
        case .settingsCard: return L10n.tr("设置卡片")
        case .control: return L10n.tr("按钮与表单控件")
        case .icon: return L10n.tr("图标")
        }
    }

    public var hitPriority: Int {
        switch self {
        case .icon: return 70
        case .control: return 60
        case .pageHeader, .sectionHeader: return 50
        case .sidebarSearch, .sidebarItem: return 40
        case .settingsCard: return 30
        case .sidebarContainer: return 20
        case .windowBackground: return 10
        }
    }
}

public struct LiveCanvasTargetFrame: Equatable, Sendable {
    public let id: String
    public let kind: LiveCanvasElementKind
    public let label: String
    public let rect: CGRect

    public init(id: String, kind: LiveCanvasElementKind, label: String, rect: CGRect) {
        self.id = id
        self.kind = kind
        self.label = label
        self.rect = rect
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

private struct LiveCanvasTargetModifier: ViewModifier {
    let id: String
    let kind: LiveCanvasElementKind
    let label: String?
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting

    func body(content: Content) -> some View {
        if isSelecting {
            content.background {
                GeometryReader { geo in
                    let frame = geo.frame(in: .named("LiveCanvasRoot"))
                    Color.clear.preference(
                        key: LiveCanvasTargetsPreferenceKey.self,
                        value: frame.width > 1 && frame.height > 1
                            ? [LiveCanvasTargetFrame(id: id, kind: kind, label: label ?? kind.localizedTitle, rect: frame)]
                            : []
                    )
                }
            }
        } else {
            content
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
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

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
        switch bg.kind {
        case .solid:
            resolvedCanvas.ignoresSafeArea()
        case .translucent:
            ZStack {
                AcrylicVisualEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
                resolvedCanvas.opacity(0.65)
            }
            .ignoresSafeArea()
        case .gradient:
            let startHex = colorScheme == .dark
                ? (bg.darkGradientStartHex ?? effective.dark.canvas)
                : (bg.lightGradientStartHex ?? effective.light.canvas)
            let endHex = colorScheme == .dark
                ? (bg.darkGradientEndHex ?? effective.dark.surface)
                : (bg.lightGradientEndHex ?? effective.light.surface)
            let startColor = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: startHex, fallback: .windowBackgroundColor))
            let endColor = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .windowBackgroundColor))
            let rad = bg.gradientAngle * .pi / 180.0
            let dx = cos(rad) * 0.5
            let dy = sin(rad) * 0.5
            LinearGradient(
                colors: [startColor, endColor],
                startPoint: UnitPoint(x: 0.5 - dx, y: 0.5 - dy),
                endPoint: UnitPoint(x: 0.5 + dx, y: 0.5 + dy)
            )
            .ignoresSafeArea()
        case .wallpaper:
            if let path = bg.wallpaperRelativePath,
               let nsImage = themeManager.loadAssetImage(relativePath: path, themeID: effective.id) {
                GeometryReader { geo in
                    ZStack {
                        Image(nsImage: nsImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .blur(radius: bg.wallpaperBlur)
                        SettingsPalette.canvas.opacity(bg.wallpaperDimOpacity)
                    }
                }
                .ignoresSafeArea()
            } else {
                SettingsPalette.canvas.ignoresSafeArea()
            }
        }
    }
}

public struct SettingsCard<Content: View>: View {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @ViewBuilder public var content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        let _ = themeManager.revision
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle()
    }
}

/// 使用 Section 的公开子视图 API 保留现有控件及绑定，支持单列与双列网格布局。
public struct SettingsForm<Content: View>: View {
    public var inset: CGFloat? = nil
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @ViewBuilder public var content: Content
    public init(inset: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }
    public var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let density = style.density
        let layout = themeManager.resolvedLayout.contentLayout
        let resolvedInset = inset ?? density.pageInset
        let sectionSpacing = density.sectionSpacing * CGFloat(style.cardSpacingScale)
        ScrollView {
            Group {
                if layout == .twoColumn {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 18, alignment: .top),
                            GridItem(.flexible(), spacing: 18, alignment: .top),
                        ],
                        alignment: .leading,
                        spacing: sectionSpacing
                    ) {
                        ForEach(sections: content) { section in
                            sectionCard(section, density: density, style: style)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: sectionSpacing) {
                        ForEach(sections: content) { section in
                            sectionCard(section, density: density, style: style)
                        }
                    }
                }
            }
            .padding(.horizontal, resolvedInset)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .hideAppKitScrollIndicators()
        .labeledContentStyle(SettingsFieldStyle())
        .toggleStyle(SettingsToggleStyle())
        .controlSize(.regular)
        .tint(SettingsPalette.accent)
        .buttonStyle(SettingsActionStyle())
    }

    @ViewBuilder
    private func sectionCard(_ section: SectionConfiguration, density: OneBoardInterfaceDensity, style: OneBoardThemeStyleTokens) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !section.header.isEmpty {
                VStack(alignment: .leading, spacing: 6) { ForEach(section.header) { $0 } }
                    .font(.system(size: 12 * style.fontScale * style.sectionHeaderScale, weight: style.headingWeightBold ? .bold : .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .liveCanvasTarget(id: "sectionHeader:\(section.id)", kind: .sectionHeader)
            }
            SettingsCard {
                VStack(spacing: 0) {
                    ForEach(section.content) { row in
                        if row.id != section.content.first?.id {
                            Divider().opacity(style.cardDividerOpacity).padding(.horizontal, 20)
                        }
                        row
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20)
                            .padding(.vertical, density.rowVerticalPadding)
                    }
                }
            }
            .liveCanvasTarget(id: "card:\(section.id)", kind: .settingsCard)
            if !section.footer.isEmpty {
                VStack(alignment: .leading, spacing: 4) { ForEach(section.footer) { $0 } }
                    .font(.system(size: 11 * style.fontScale * style.captionScale))
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .padding(.horizontal, 4)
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

    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    public init(targetID: String? = nil, defaultSymbol: String, defaultColor: Color, size: CGFloat = 22) {
        self.targetID = targetID
        self.defaultSymbol = defaultSymbol
        self.defaultColor = defaultColor
        self.size = size
    }

    public var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let customSpec = targetID.flatMap { themeManager.customIcon(for: $0) }
        let resolvedColor: Color = {
            if let hex = customSpec?.colorHex {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            }
            switch style.iconTintMode {
            case .multiColor: return defaultColor
            case .themeAccent: return SettingsPalette.accent
            case .monochrome: return Color.secondary
            }
        }()

        Group {
            if let customSpec {
                switch customSpec.kind {
                case .image:
                    if let nsImg = themeManager.loadAssetImage(relativePath: customSpec.value, themeID: themeManager.effectiveTheme.id) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: size, height: size)
                            .clipShape(badgeClipShape(shape: style.iconShape))
                    } else {
                        symbolView(symbol: defaultSymbol, color: resolvedColor, shape: style.iconShape, tintMode: style.iconTintMode)
                    }
                case .emoji:
                    ZStack {
                        badgeBackground(color: resolvedColor.opacity(0.16), shape: style.iconShape)
                        Text(customSpec.value)
                            .font(.system(size: size * 0.62))
                    }
                    .frame(width: size, height: size)
                case .sfSymbol:
                    symbolView(symbol: customSpec.value, color: resolvedColor, shape: style.iconShape, tintMode: style.iconTintMode)
                }
            } else {
                symbolView(symbol: defaultSymbol, color: resolvedColor, shape: style.iconShape, tintMode: style.iconTintMode)
            }
        }
        .accessibilityHidden(true)
        .liveCanvasTarget(id: "icon:\(targetID ?? defaultSymbol)", kind: .icon, label: L10n.tr("图标"))
    }

    @ViewBuilder
    private func symbolView(symbol: String, color: Color, shape: OneBoardIconShape, tintMode: OneBoardIconTintMode) -> some View {
        if shape == .plainGlyph || tintMode == .monochrome {
            Image(systemName: symbol)
                .font(.system(size: size * 0.64, weight: .medium))
                .foregroundStyle(tintMode == .monochrome ? Color.secondary : color)
                .frame(width: size, height: size)
        } else {
            ZStack {
                badgeBackground(color: color, shape: shape)
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }

    @ViewBuilder
    private func badgeBackground(color: Color, shape: OneBoardIconShape) -> some View {
        switch shape {
        case .roundedSquare:
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(color)
        case .circle:
            Circle().fill(color)
        case .plainGlyph:
            Color.clear
        }
    }

    private func badgeClipShape(shape: OneBoardIconShape) -> AnyShape {
        switch shape {
        case .circle:
            return AnyShape(Circle())
        case .roundedSquare, .plainGlyph:
            return AnyShape(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
        }
    }
}

public struct SettingsBadgeIcon: View {
    public let symbol: String
    public let color: Color
    public var size: CGFloat = 22
    public var targetID: String? = nil

    public init(symbol: String, color: Color, size: CGFloat = 22, targetID: String? = nil) {
        self.symbol = symbol
        self.color = color
        self.size = size
        self.targetID = targetID
    }

    public var body: some View {
        OneBoardCustomIconView(targetID: targetID, defaultSymbol: symbol, defaultColor: color, size: size)
    }
}

public struct SettingsActionStyle: ButtonStyle {
    public var prominent = false
    @Environment(\.isEnabled) private var enabled
    public init(prominent: Bool = false) { self.prominent = prominent }
    public func makeBody(configuration: Configuration) -> some View {
        Action(configuration: configuration, prominent: prominent, enabled: enabled)
    }

    private struct Action: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let enabled: Bool
        @State private var hovered = false
        @ObservedObject private var themeManager = OneBoardThemeManager.shared
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let _ = themeManager.revision
            let style = themeManager.resolvedStyle
            let buttonStyle = style.buttonStyle
            let buttonShape = style.buttonShape
            let buttonSize = style.buttonSize
            let cornerRadius: CGFloat = buttonStyle == .pill ? 999 : buttonShape.cornerRadius
            let accentColor = SettingsPalette.resolved(
                \.accent,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
            )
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
                guard prominent else { return SettingsPalette.ink }
                switch buttonStyle {
                case .filled, .pill: return onAccentColor
                case .soft, .outlined: return accentColor
                }
            }()

            let bgColor: Color = {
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

            let borderColor: Color = {
                if prominent && buttonStyle == .outlined {
                    return accentColor.opacity(hovered ? 0.85 : 0.65)
                }
                if !prominent, let secBorder = style.secondaryButtonBorderHex, !secBorder.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: secBorder, fallback: .separatorColor))
                }
                return hovered && enabled ? accentColor.opacity(0.45) : .clear
            }()

            configuration.label
                .font(.system(size: buttonSize.fontSize, weight: .medium))
                .padding(.horizontal, buttonSize.horizontalPadding)
                .frame(minHeight: buttonSize.minHeight)
                .foregroundStyle(fgColor)
                .background(bgColor, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: prominent && buttonStyle == .outlined ? 1.2 : 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .liveCanvasTarget(id: prominent ? "control:primaryButton" : "control:secondaryButton", kind: .control, label: prominent ? L10n.tr("主要按钮") : L10n.tr("次要按钮"))
                .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
                .animation(reduceMotion ? nil : .spring(response: 0.2, dampingFraction: 0.78), value: configuration.isPressed)
                .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
                .onHover { hovered = $0 }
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
        let hasCustomIcon = targetID.flatMap { themeManager.customIcon(for: $0) } != nil
        let defaultAccent = SettingsPalette.resolved(
            \.accent,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
        )
        let activeAccent: Color = {
            if sidebar.useIndependentStyle,
               let hex = colorScheme == .dark ? sidebar.darkActiveAccentHex : sidebar.lightActiveAccentHex,
               !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            }
            return defaultAccent
        }()
        let baseTextColor: Color = {
            if sidebar.useIndependentStyle,
               let hex = colorScheme == .dark ? sidebar.darkTextHex : sidebar.lightTextHex,
               !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .white))
            }
            return SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme)
        }()
        let isIndependent = sidebar.useIndependentStyle
        let activeStyle = sidebar.activeItemStyle

        let fgColor: Color = {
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

        Button(action: action) {
            HStack(spacing: 9) {
                if hasCustomIcon || iconColor != nil {
                    OneBoardCustomIconView(
                        targetID: targetID,
                        defaultSymbol: icon,
                        defaultColor: iconColor ?? activeAccent,
                        size: 22
                    )
                    .scaleEffect(hovered && !reduceMotion ? 1.06 : 1)
                } else {
                    Image(systemName: icon)
                        .accessibilityHidden(true)
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 22)
                }
                Text(L10n.tr(title)).font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .help(L10n.tr(title))
                Spacer(minLength: 0)
                Circle()
                    .fill(activeStyle == .accentSolid && isIndependent ? Color.black.opacity(0.65) : activeAccent)
                    .frame(width: 5, height: 5)
                    .scaleEffect(selected ? 1 : 0.4)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(fgColor)
            .padding(.horizontal, 10)
            .padding(.vertical, compact ? 4 : 8)
            .background {
                if selected {
                    Group {
                        switch activeStyle {
                        case .softPill:
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isIndependent ? Color.white.opacity(0.22) : activeAccent.opacity(0.11))
                        case .accentSolid:
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(activeAccent)
                        case .leftBar:
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isIndependent ? Color.white.opacity(0.16) : activeAccent.opacity(0.09))
                                RoundedRectangle(cornerRadius: 2, style: .continuous)
                                    .fill(activeAccent)
                                    .frame(width: 3.5)
                                    .padding(.vertical, 6)
                                    .padding(.leading, 2)
                            }
                        case .glow:
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isIndependent ? Color.white.opacity(0.18) : activeAccent.opacity(0.12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(activeAccent.opacity(0.75), lineWidth: 1.2)
                                )
                                .shadow(color: activeAccent.opacity(0.28), radius: 6, y: 1)
                        }
                    }
                    .modifier(OptionalMatchedGeometry(id: "settings.sidebar.selection", namespace: namespace))
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill((isIndependent ? Color.white : Color.primary).opacity(hovered ? (isIndependent ? 0.12 : 0.045) : 0))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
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
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            configuration.label.font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            SettingsCard { configuration.content.padding(18) }
        }
    }
}


public struct SettingsToggleStyle: ToggleStyle {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let _ = themeManager.revision
        let toggleAccent: Color = {
            if let hex = themeManager.resolvedStyle.toggleAccentHex, !hex.isEmpty {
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
            Spacer()
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(toggleAccent)
        }
    }
}

public struct SettingsFieldStyle: LabeledContentStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 24) {
            configuration.label.font(.system(size: 13, weight: .medium))
            Spacer(minLength: 20)
            configuration.content.foregroundStyle(.secondary)
        }
    }
}

/// 设置页和工具箱共用品牌区，支持自定义 `app.brand` 图标。
public struct WorkspaceSidebarBrand: View {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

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
        let brandTextColor: Color = {
            if sidebar.useIndependentStyle,
               let hex = colorScheme == .dark ? sidebar.darkTextHex : sidebar.lightTextHex,
               !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .white))
            }
            return SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme)
        }()
        HStack(spacing: 10) {
            if themeManager.customIcon(for: "app.brand") != nil {
                OneBoardCustomIconView(
                    targetID: "app.brand",
                    defaultSymbol: "square.stack.3d.up.fill",
                    defaultColor: SettingsPalette.accent,
                    size: 42
                )
            } else if let icon = Self.appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 21)).foregroundStyle(SettingsPalette.onAccent)
                    .frame(width: 42, height: 42)
                    .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("OneBoard")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(brandTextColor)
            }
        }.padding(.horizontal, 12).padding(.bottom, 22)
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
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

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
        let accentColor = SettingsPalette.resolved(
            \.accent,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
        )
        let surfaceColor = SettingsPalette.resolved(
            \.surface,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(white: 0.18, alpha: 1) : .white
        )
        let borderColor = SettingsPalette.resolved(
            \.border,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.09)
        )
        let hoverColor = SettingsPalette.resolved(
            \.hover,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)
        )

        return Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(.system(size: compact ? 11.5 : 12, weight: .medium))
                    .foregroundStyle(enabled ? SettingsPalette.ink : SettingsPalette.muted)
                    .lineLimit(1)
                if width != nil {
                    Spacer(minLength: 4)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, compact ? 9 : 10)
            .frame(minWidth: width, minHeight: compact ? 26 : InterfaceMetrics.controlHeight, alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
            .background(
                hovered && enabled ? hoverColor : surfaceColor,
                in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                    .strokeBorder(hovered && enabled ? accentColor.opacity(0.45) : borderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(DropdownMenuAnchor { view in
            if anchorView !== view {
                DispatchQueue.main.async { anchorView = view }
            }
        })
        .opacity(enabled ? 1 : 0.45)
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
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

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
        let hoverColor = SettingsPalette.resolved(
            \.hover,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)
        )
        let borderColor = SettingsPalette.resolved(
            \.border,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.09)
        )
        let segmentedAccent = SettingsPalette.resolvedSegmentedAccent(colorScheme: colorScheme)

        return HStack(spacing: 3) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: compact ? 11.5 : 12, weight: selection == option.value ? .semibold : .medium))
                        .lineLimit(1)
                }
                .buttonStyle(FeatureSelectionStyle(selected: selection == option.value, horizontalPadding: compact ? 8 : 11, accentOverride: segmentedAccent))
            }
        }
        .padding(3)
        .background(
            hoverColor.opacity(0.65),
            in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius + 3, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius + 3, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .fixedSize(horizontal: true, vertical: true)
        .liveCanvasTarget(id: "control:segmented:\(title ?? "picker")", kind: .control, label: L10n.tr("分段选择器"))
    }
}
