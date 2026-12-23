import OneBoardCore
import SwiftUI

/// 所有工具外壳共享中性底色、强调色和控件尺寸。
public enum FeaturePalette {
    public static var accent: Color { SettingsPalette.accent }
    public static let text = Color.primary
    public static let secondary = Color.secondary
    public static var surface: Color { SettingsPalette.surface }
    public static var border: Color { SettingsPalette.border }
    public static var hover: Color { SettingsPalette.hover }
}

public enum InterfaceMotion {
    public static let feedback = Animation.timingCurve(0.2, 0, 0, 1, duration: 0.15)
    public static let revealDuration: TimeInterval = 0.3
    public static let dismissDuration: TimeInterval = 0.2

    public static func panelDuration(presenting: Bool, reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : (presenting ? revealDuration : dismissDuration)
    }
}

public struct FeaturePanelHeader<Actions: View>: View {
    public let title: String
    public let subtitle: String
    public let icon: String
    @ViewBuilder public var actions: Actions
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID

    public init(title: String, subtitle: String, icon: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.actions = actions()
    }

    public var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let barID = "panelHeader:\(envPageID)"
        let titleID = "panelHeader:title:\(envPageID)"
        let subtitleID = "panelHeader:subtitle:\(envPageID)"
        let iconID = "panelHeader:icon:\(envPageID)"
        let barOv = themeManager.resolvedOverride(elementID: barID, role: "pageHeaderBar", pageID: envPageID)
        let titleOv = themeManager.resolvedOverride(elementID: titleID, role: "cardTitle", pageID: envPageID)
        let subOv = themeManager.resolvedOverride(elementID: subtitleID, role: "cardSubtitle", pageID: envPageID)
        let iconOv = themeManager.resolvedOverride(elementID: iconID, role: "icon", pageID: envPageID)

        let barRadius = CGFloat(barOv?.cornerRadius ?? 0)
        let barBlur = min(24.0, max(0.0, barOv?.blur ?? 0.0))
        let barMaterial: Material = barBlur >= 16 ? .regularMaterial : (barBlur >= 8 ? .thinMaterial : .ultraThinMaterial)
        let barBorderColor = barOv?.borderColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor))
        }
        let barBorderWidth = CGFloat(barOv?.borderWidth ?? (barBorderColor != nil ? 1.0 : 0.0))
        let barShadowOpacity = min(0.45, max(0.0, barOv?.shadowOpacity ?? 0.0))
        let barShadowRadius = CGFloat(min(28.0, max(0.0, barOv?.shadowRadius ?? (barShadowOpacity > 0.005 ? 8 : 0))))
        let barShadowColor = barOv?.shadowColorHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .black))
        } ?? Color.black

        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 19 * CGFloat(iconOv?.fontScale ?? 1.0), weight: .medium))
                .foregroundStyle((iconOv?.accentHex ?? iconOv?.textColorHex).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? FeaturePalette.accent)
                .frame(width: 24, height: 24)
                .opacity(iconOv?.isHidden == true ? 0.25 : (iconOv?.opacity ?? 1.0))
                .liveCanvasTarget(id: iconID, kind: .icon, label: L10n.tr("图标"))
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr(title))
                    .font(OneBoardFontResolver.font(size: 15 * style.fontScale * (titleOv?.fontScale ?? 1.0), weight: .semibold, style: style))
                    .foregroundStyle(titleOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                    .opacity(titleOv?.isHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                    .liveCanvasTarget(id: titleID, kind: .cardTitle, label: L10n.tr("卡片标题"))
                if !subtitle.isEmpty {
                    Text(L10n.tr(subtitle))
                        .font(OneBoardFontResolver.font(size: 12 * style.fontScale * (subOv?.fontScale ?? 1.0), style: style))
                        .foregroundStyle(subOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                        .lineLimit(2)
                        .opacity(subOv?.isHidden == true ? 0.25 : (subOv?.opacity ?? 1.0))
                        .liveCanvasTarget(id: subtitleID, kind: .cardSubtitle, label: L10n.tr("说明文字"))
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(InterfaceMetrics.panelInset * CGFloat(barOv?.paddingScale ?? 1.0))
        .background {
            let barShape = RoundedRectangle(cornerRadius: barRadius, style: .continuous)
            ZStack {
                if barBlur > 0.5 {
                    barShape.fill(barMaterial)
                }
                if let bgHex = barOv?.backgroundHex, !bgHex.isEmpty {
                    let startC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear))
                    if let endHex = barOv?.backgroundEndHex, !endHex.isEmpty {
                        let endC = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: endHex, fallback: .clear))
                        barShape.fill(LinearGradient(colors: [startC, endC], startPoint: .leading, endPoint: .trailing))
                    } else {
                        barShape.fill(startC)
                    }
                }
            }
        }
        .overlay {
            if let barBorderColor, barBorderWidth > 0 {
                RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                    .strokeBorder(barBorderColor, lineWidth: barBorderWidth)
            }
        }
        .shadow(
            color: barShadowColor.opacity(barShadowOpacity),
            radius: barShadowOpacity > 0.005 ? barShadowRadius : 0,
            y: barShadowOpacity > 0.005 ? 2 : 0
        )
        .opacity(barOv?.isHidden == true ? 0.25 : (barOv?.opacity ?? 1.0))
        .liveCanvasTarget(id: barID, kind: .pageHeaderBar, label: L10n.tr("页眉栏"))
    }
}

public struct FeaturePanelIconButton: View {
    public let icon: String
    public let title: String
    public var selected = false
    public let action: () -> Void
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID

    public init(icon: String, title: String, selected: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.selected = selected
        self.action = action
    }

    public var body: some View {
        let _ = themeManager.revision
        let targetID = "iconBtn:\(envPageID):\(icon)"
        let ov = themeManager.resolvedOverride(elementID: targetID, role: "iconButton", pageID: envPageID)
        let accentOverride = ov?.accentHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) }
        let cornerOverride = ov?.cornerRadius.map { CGFloat($0) }
        let fgOverride = ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) }
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12 * CGFloat(ov?.fontScale ?? 1.0), weight: .medium))
                .foregroundStyle(fgOverride ?? (selected ? (accentOverride ?? FeaturePalette.accent) : FeaturePalette.text))
                .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
        }
        .buttonStyle(FeatureSelectionStyle(selected: selected, horizontalPadding: 0, accentOverride: accentOverride, cornerRadiusOverride: cornerOverride))
        .background {
            if let bgHex = ov?.backgroundHex, !bgHex.isEmpty {
                RoundedRectangle(cornerRadius: cornerOverride ?? InterfaceMetrics.controlRadius, style: .continuous)
                    .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)))
            }
        }
        .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        .liveCanvasTarget(id: targetID, kind: .iconButton, label: L10n.tr("图标按钮"))
        .help(title)
        .accessibilityLabel(title)
    }
}

/// 筛选、分段选项和图标按钮使用同一组反馈，点击与键盘动作即时生效。
public struct FeatureSelectionStyle: ButtonStyle {
    public let selected: Bool
    public var horizontalPadding: CGFloat = 10
    public var accentOverride: Color? = nil
    public var selectedTextColorOverride: Color? = nil
    public var cornerRadiusOverride: CGFloat? = nil
    @Environment(\.isEnabled) private var enabled

    public init(
        selected: Bool,
        horizontalPadding: CGFloat = 10,
        accentOverride: Color? = nil,
        selectedTextColorOverride: Color? = nil,
        cornerRadiusOverride: CGFloat? = nil
    ) {
        self.selected = selected
        self.horizontalPadding = horizontalPadding
        self.accentOverride = accentOverride
        self.selectedTextColorOverride = selectedTextColorOverride
        self.cornerRadiusOverride = cornerRadiusOverride
    }

    public func makeBody(configuration: Configuration) -> some View {
        Selection(
            configuration: configuration,
            selected: selected,
            horizontalPadding: horizontalPadding,
            accentOverride: accentOverride,
            selectedTextColorOverride: selectedTextColorOverride,
            cornerRadiusOverride: cornerRadiusOverride,
            enabled: enabled
        )
    }

    private struct Selection: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let horizontalPadding: CGFloat
        let accentOverride: Color?
        let selectedTextColorOverride: Color?
        let cornerRadiusOverride: CGFloat?
        let enabled: Bool
        @State private var hovered = false
        @ObservedObject private var themeManager = OneBoardThemeManager.shared
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let _ = themeManager.revision
            let accentColor = accentOverride ?? SettingsPalette.resolved(
                \.accent,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1) : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
            )
            let hoverColor = SettingsPalette.resolved(
                \.hover,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)
            )
            let radius = cornerRadiusOverride ?? InterfaceMetrics.controlRadius
            let selectedFg = selectedTextColorOverride ?? accentColor
            configuration.label
                .font(OneBoardFontResolver.font(size: 12, weight: selected ? .semibold : .medium))
                .padding(.horizontal, horizontalPadding)
                .frame(minHeight: InterfaceMetrics.controlHeight)
                .foregroundStyle(selected ? selectedFg : FeaturePalette.text)
                .background(selected ? accentColor.opacity(0.14) : hovered && enabled ? hoverColor : .clear,
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(selected ? accentColor.opacity(0.28) : .clear))
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
                .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
                .onHover { hovered = $0 }
        }
    }
}

public struct FeatureEmptyState: View {
    public let title: String
    public let subtitle: String
    public let icon: String
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID

    public init(title: String, subtitle: String, icon: String) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
    }

    public var body: some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let iconID = "emptyState:icon:\(envPageID)"
        let titleID = "emptyState:title:\(envPageID)"
        let subID = "emptyState:subtitle:\(envPageID)"
        let iconOv = themeManager.resolvedOverride(elementID: iconID, role: "icon", pageID: envPageID)
        let titleOv = themeManager.resolvedOverride(elementID: titleID, role: "cardTitle", pageID: envPageID)
        let subOv = themeManager.resolvedOverride(elementID: subID, role: "cardSubtitle", pageID: envPageID)

        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28 * CGFloat(iconOv?.fontScale ?? 1.0), weight: .regular))
                .foregroundStyle((iconOv?.accentHex ?? iconOv?.textColorHex).flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? FeaturePalette.accent)
                .opacity(iconOv?.isHidden == true ? 0.25 : (iconOv?.opacity ?? 1.0))
                .liveCanvasTarget(id: iconID, kind: .icon, label: L10n.tr("图标"))
            Text(L10n.tr(title))
                .font(OneBoardFontResolver.font(size: 13 * style.fontScale * (titleOv?.fontScale ?? 1.0), weight: .medium, style: style))
                .foregroundStyle(titleOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                .opacity(titleOv?.isHidden == true ? 0.25 : (titleOv?.opacity ?? 1.0))
                .liveCanvasTarget(id: titleID, kind: .cardTitle, label: L10n.tr("卡片标题"))
            if !subtitle.isEmpty {
                Text(L10n.tr(subtitle))
                    .font(OneBoardFontResolver.font(size: 12 * style.fontScale * (subOv?.fontScale ?? 1.0), style: style))
                    .foregroundStyle(subOv?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .opacity(subOv?.isHidden == true ? 0.25 : (subOv?.opacity ?? 1.0))
                    .liveCanvasTarget(id: subID, kind: .cardSubtitle, label: L10n.tr("说明文字"))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}

private struct FeatureCardModifier: ViewModifier {
    var elementID: String? = nil
    var role: String = "settingsCard"
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting
    @Environment(\.liveCanvasPageID) private var envPageID

    func body(content: Content) -> some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let ov = themeManager.resolvedOverride(elementID: elementID, role: role, pageID: envPageID)
        let isHidden = ov?.isHidden ?? false
        let cardStyle = style.cardStyle
        let borderWidth = CGFloat(min(3.0, max(0.0, ov?.borderWidth ?? style.cardBorderWidth)))
        let cardOpacity = min(1.0, max(0.1, ov?.opacity ?? style.cardOpacity))
        let cardBlur = min(24.0, max(0.0, ov?.blur ?? style.cardBlur))
        let shadowOpacity = min(0.45, max(0.0, ov?.shadowOpacity ?? style.cardShadowOpacity))
        let shadowRadius = CGFloat(min(28.0, max(0.0, ov?.shadowRadius ?? style.cardShadowRadius)))
        let shadowHex = ov?.shadowColorHex ?? style.cardShadowHex
        let shadowColor: Color = {
            if let hex = shadowHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .black))
            }
            return colorScheme == .dark
                ? Color.black
                : Color(red: 0.05, green: 0.16, blue: 0.28)
        }()
        let radius = CGFloat(ov?.cornerRadius ?? Double(InterfaceMetrics.cardRadius))
        let baseSurface = SettingsPalette.resolved(
            \.surface,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor(white: 0.18, alpha: 1) : .white
        )
        let surfaceColor: Color = {
            if let hex = ov?.backgroundHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .windowBackgroundColor))
            }
            return baseSurface
        }()
        let gradientEndHex = ov?.backgroundEndHex ?? style.cardGradientEndHex
        let gradientEndColor: Color? = gradientEndHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .windowBackgroundColor))
        }
        let borderColor: Color = {
            if let hex = ov?.borderColorHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .separatorColor))
            }
            if let hex = style.cardBorderColorHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .separatorColor))
            }
            return SettingsPalette.resolved(
                \.border,
                colorScheme: colorScheme,
                fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.09)
            )
        }()
        let topAccentHex = ov?.topAccentHex ?? style.cardTopAccentHex
        let topAccentColor: Color? = topAccentHex.flatMap {
            $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue))
        }
        let cornerBadge = (ov?.cornerBadge ?? style.cardCornerBadge)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let innerHighlight = min(0.6, max(0.0, style.cardInnerHighlightOpacity))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let effectiveMaterial: Material = {
            if cardBlur >= 16 { return .regularMaterial }
            if cardBlur >= 8 { return .thinMaterial }
            return .ultraThinMaterial
        }()

        let styled = cardBody(
            content: content,
            cardStyle: cardStyle,
            shape: shape,
            surfaceColor: surfaceColor,
            gradientEndColor: gradientEndColor,
            borderColor: borderColor,
            borderWidth: borderWidth,
            cardOpacity: cardOpacity,
            cardBlur: cardBlur,
            effectiveMaterial: effectiveMaterial,
            shadowColor: shadowColor,
            shadowOpacity: shadowOpacity,
            shadowRadius: shadowRadius,
            innerHighlight: innerHighlight,
            topAccentColor: topAccentColor,
            topAccentHeight: CGFloat(style.cardTopAccentHeight),
            cornerBadge: cornerBadge
        )
        .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)

        if isHidden {
            if isSelecting {
                styled
                    .opacity(0.28)
                    .overlay(
                        shape.strokeBorder(Color.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    )
            } else {
                styled.hidden().frame(height: 0).clipped()
            }
        } else {
            styled
        }
    }

    @ViewBuilder
    private func cardFill(shape: RoundedRectangle, surfaceColor: Color, gradientEndColor: Color?, opacity: Double) -> some View {
        if let endColor = gradientEndColor {
            shape.fill(
                LinearGradient(
                    colors: [surfaceColor.opacity(opacity), endColor.opacity(opacity)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        } else {
            shape.fill(surfaceColor.opacity(opacity))
        }
    }

    @ViewBuilder
    private func cardBody(
        content: Content,
        cardStyle: OneBoardCardStyle,
        shape: RoundedRectangle,
        surfaceColor: Color,
        gradientEndColor: Color?,
        borderColor: Color,
        borderWidth: CGFloat,
        cardOpacity: Double,
        cardBlur: Double,
        effectiveMaterial: Material,
        shadowColor: Color,
        shadowOpacity: Double,
        shadowRadius: CGFloat,
        innerHighlight: Double,
        topAccentColor: Color?,
        topAccentHeight: CGFloat,
        cornerBadge: String?
    ) -> some View {
        let baseContent = content
            .background {
                switch cardStyle {
                case .bordered, .elevated:
                    if cardBlur > 0.5 {
                        shape.fill(effectiveMaterial)
                            .overlay(cardFill(shape: shape, surfaceColor: surfaceColor, gradientEndColor: gradientEndColor, opacity: cardOpacity))
                    } else {
                        cardFill(shape: shape, surfaceColor: surfaceColor, gradientEndColor: gradientEndColor, opacity: cardOpacity)
                    }
                case .flat:
                    let flatOpacity = cardOpacity * (colorScheme == .dark ? 0.90 : 0.96)
                    if cardBlur > 0.5 {
                        shape.fill(effectiveMaterial)
                            .overlay(cardFill(shape: shape, surfaceColor: surfaceColor, gradientEndColor: gradientEndColor, opacity: flatOpacity))
                    } else {
                        cardFill(shape: shape, surfaceColor: surfaceColor, gradientEndColor: gradientEndColor, opacity: flatOpacity)
                    }
                case .glass:
                    shape.fill(cardBlur >= 14 ? .thinMaterial : .ultraThinMaterial)
                        .overlay(cardFill(
                            shape: shape,
                            surfaceColor: surfaceColor,
                            gradientEndColor: gradientEndColor,
                            opacity: min(0.85, cardOpacity * (colorScheme == .dark ? 0.24 : 0.36))
                        ))
                }
            }
            .overlay(alignment: .top) {
                if let topAccentColor {
                    topAccentColor
                        .frame(height: max(2, topAccentHeight))
                        .frame(maxWidth: .infinity)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if innerHighlight > 0.01 {
                    LinearGradient(
                        colors: [Color.white.opacity(innerHighlight), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 18)
                    .allowsHitTesting(false)
                }
            }
            .clipShape(shape)
            .overlay {
                switch cardStyle {
                case .bordered:
                    shape.strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth)
                case .flat:
                    EmptyView()
                case .elevated:
                    shape.strokeBorder(borderWidth > 0 ? borderColor.opacity(0.75) : .clear, lineWidth: borderWidth)
                case .glass:
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.26 : 0.68),
                                Color.white.opacity(colorScheme == .dark ? 0.08 : 0.18),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(0.5, borderWidth)
                    )
                }
            }
            .overlay(alignment: .topTrailing) {
                if let badge = cornerBadge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SettingsPalette.onAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(topAccentColor ?? SettingsPalette.accent, in: Capsule())
                        .padding(.top, 7)
                        .padding(.trailing, 8)
                        .allowsHitTesting(false)
                }
            }

        switch cardStyle {
        case .bordered, .flat:
            if shadowOpacity > 0.005 {
                baseContent.shadow(
                    color: shadowColor.opacity(shadowOpacity),
                    radius: shadowRadius * 0.6,
                    x: 0,
                    y: max(1, shadowRadius * 0.2)
                )
            } else {
                baseContent
            }
        case .elevated:
            baseContent
                .shadow(
                    color: shadowColor.opacity(colorScheme == .dark ? min(0.55, shadowOpacity * 2.5) : shadowOpacity),
                    radius: shadowRadius,
                    x: 0,
                    y: max(1, shadowRadius * 0.35)
                )
                .shadow(
                    color: shadowColor.opacity(shadowOpacity * 0.45),
                    radius: 2,
                    x: 0,
                    y: 1
                )
        case .glass:
            baseContent
                .shadow(
                    color: shadowColor.opacity(colorScheme == .dark ? min(0.45, shadowOpacity * 2.0) : shadowOpacity * 0.8),
                    radius: max(4, shadowRadius * 0.7),
                    x: 0,
                    y: 3
                )
        }
    }
}

private struct SidebarSurfaceModifier: ViewModifier {
    var elementID: String? = "sidebar:container"
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let _ = themeManager.revision
        let effective = themeManager.effectiveTheme
        let sidebar = effective.sidebar
        let ov = themeManager.resolvedOverride(elementID: elementID, role: "sidebarContainer", pageID: "sidebar")
        let radius = CGFloat(ov?.cornerRadius ?? sidebar.cornerRadius ?? Double(InterfaceMetrics.cardRadius))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        if !sidebar.useIndependentStyle && ov == nil && sidebar.cornerRadius == nil {
            content.featureCardStyle(elementID: elementID)
        } else if !sidebar.useIndependentStyle && ov == nil {
            content.featureCardStyle(elementID: elementID)
                .clipShape(shape)
        } else {
            let startHex = ov?.backgroundHex
                ?? (colorScheme == .dark ? sidebar.darkBackgroundHex : sidebar.lightBackgroundHex)
                ?? (colorScheme == .dark ? effective.dark.surface : effective.light.surface)
            let endHex = ov?.backgroundEndHex
                ?? (colorScheme == .dark ? sidebar.darkGradientEndHex : sidebar.lightGradientEndHex)
            let startColor = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: startHex, fallback: .systemBlue))
            let endColor = endHex.flatMap { $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) }
            let opacity = min(1.0, max(0.1, ov?.opacity ?? sidebar.opacity))
            let blur = min(24.0, max(0.0, ov?.blur ?? sidebar.blur))
            let borderWidth = CGFloat(min(2.5, max(0.0, ov?.borderWidth ?? sidebar.borderWidth)))
            let borderColor: Color = {
                if let hex = ov?.borderColorHex ?? (colorScheme == .dark ? sidebar.darkBorderHex : sidebar.lightBorderHex), !hex.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .separatorColor))
                }
                return Color.white.opacity(colorScheme == .dark ? 0.14 : 0.28)
            }()
            let shadowOpacity = min(0.45, max(0.0, ov?.shadowOpacity ?? sidebar.shadowOpacity))
            let shadowRadius = CGFloat(min(28.0, max(0.0, ov?.shadowRadius ?? sidebar.shadowRadius)))
            let material: Material = blur >= 14 ? .regularMaterial : (blur >= 6 ? .thinMaterial : .ultraThinMaterial)

            content
                .background {
                    ZStack {
                        if blur > 0.5 {
                            shape.fill(material)
                        }
                        if let endColor {
                            shape.fill(
                                LinearGradient(
                                    colors: [startColor.opacity(opacity), endColor.opacity(opacity)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        } else {
                            shape.fill(startColor.opacity(opacity))
                        }
                    }
                }
                .overlay(
                    shape.strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth)
                )
                .shadow(
                    color: startColor.opacity(colorScheme == .dark ? min(0.5, shadowOpacity * 1.6) : shadowOpacity),
                    radius: shadowRadius,
                    x: 0,
                    y: 5
                )
        }
    }
}

public struct FeaturePanelModifier: ViewModifier {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared

    public init() {}
    public func body(content: Content) -> some View {
        let _ = themeManager.revision
        content
            .environment(\.locale, Locale(identifier: L10n.language))
            .foregroundStyle(FeaturePalette.text)
            .font(OneBoardFontResolver.font(size: 13))
            .tint(FeaturePalette.accent)
            .buttonStyle(SettingsActionStyle())
            .background(SettingsBackdrop())
            .clipShape(RoundedRectangle(cornerRadius: InterfaceMetrics.panelRadius))
            .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.panelRadius).strokeBorder(FeaturePalette.border))
    }
}

public extension View {
    func featurePanelStyle() -> some View { modifier(FeaturePanelModifier()) }
    func featureCardStyle(elementID: String? = nil, role: String = "settingsCard") -> some View { modifier(FeatureCardModifier(elementID: elementID, role: role)) }
    func sidebarSurfaceStyle(elementID: String? = "sidebar:container") -> some View { modifier(SidebarSurfaceModifier(elementID: elementID)) }
}
