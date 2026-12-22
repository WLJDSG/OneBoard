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

    public init(title: String, subtitle: String, icon: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.actions = actions()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(FeaturePalette.accent)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.tr(title)).font(.system(size: 15, weight: .semibold))
                if !subtitle.isEmpty {
                    Text(L10n.tr(subtitle)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(InterfaceMetrics.panelInset)
    }
}

public struct FeaturePanelIconButton: View {
    public let icon: String
    public let title: String
    public var selected = false
    public let action: () -> Void

    public init(icon: String, title: String, selected: Bool = false, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.selected = selected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: InterfaceMetrics.controlHeight, height: InterfaceMetrics.controlHeight)
        }
        .buttonStyle(FeatureSelectionStyle(selected: selected, horizontalPadding: 0))
        .help(title)
        .accessibilityLabel(title)
    }
}

/// 筛选、分段选项和图标按钮使用同一组反馈，点击与键盘动作即时生效。
public struct FeatureSelectionStyle: ButtonStyle {
    public let selected: Bool
    public var horizontalPadding: CGFloat = 10
    public var accentOverride: Color? = nil
    @Environment(\.isEnabled) private var enabled

    public init(selected: Bool, horizontalPadding: CGFloat = 10, accentOverride: Color? = nil) {
        self.selected = selected
        self.horizontalPadding = horizontalPadding
        self.accentOverride = accentOverride
    }

    public func makeBody(configuration: Configuration) -> some View {
        Selection(configuration: configuration, selected: selected, horizontalPadding: horizontalPadding, accentOverride: accentOverride, enabled: enabled)
    }

    private struct Selection: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let horizontalPadding: CGFloat
        let accentOverride: Color?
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
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, horizontalPadding)
                .frame(minHeight: InterfaceMetrics.controlHeight)
                .foregroundStyle(selected ? accentColor : FeaturePalette.text)
                .background(selected ? accentColor.opacity(0.12) : hovered && enabled ? hoverColor : .clear,
                            in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius)
                    .strokeBorder(selected ? accentColor.opacity(0.24) : .clear))
                .contentShape(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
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

    public init(title: String, subtitle: String, icon: String) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
    }

    public var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 28, weight: .regular))
                .foregroundStyle(FeaturePalette.accent)
            Text(L10n.tr(title)).font(.system(size: 13, weight: .medium))
            if !subtitle.isEmpty {
                Text(L10n.tr(subtitle)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}

private struct FeatureCardModifier: ViewModifier {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let _ = themeManager.revision
        let style = themeManager.resolvedStyle
        let cardStyle = style.cardStyle
        let borderWidth = CGFloat(min(2.5, max(0.0, style.cardBorderWidth)))
        let cardOpacity = min(1.0, max(0.2, style.cardOpacity))
        let cardBlur = min(24.0, max(0.0, style.cardBlur))
        let shadowOpacity = min(0.45, max(0.0, style.cardShadowOpacity))
        let shadowRadius = CGFloat(min(28.0, max(0.0, style.cardShadowRadius)))
        let shadowColor: Color = {
            if let hex = style.cardShadowHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .black))
            }
            return colorScheme == .dark
                ? Color.black
                : Color(red: 0.05, green: 0.16, blue: 0.28)
        }()
        let radius = InterfaceMetrics.cardRadius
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
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let effectiveMaterial: Material = {
            if cardBlur >= 16 { return .regularMaterial }
            if cardBlur >= 8 { return .thinMaterial }
            return .ultraThinMaterial
        }()

        switch cardStyle {
        case .bordered:
            content
                .background {
                    if cardBlur > 0.5 {
                        shape.fill(effectiveMaterial)
                            .overlay(shape.fill(surfaceColor.opacity(cardOpacity)))
                    } else {
                        shape.fill(surfaceColor.opacity(cardOpacity))
                    }
                }
                .overlay(shape.strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth))
        case .flat:
            content
                .background {
                    let flatOpacity = cardOpacity * (colorScheme == .dark ? 0.90 : 0.96)
                    if cardBlur > 0.5 {
                        shape.fill(effectiveMaterial)
                            .overlay(shape.fill(surfaceColor.opacity(flatOpacity)))
                    } else {
                        shape.fill(surfaceColor.opacity(flatOpacity))
                    }
                }
        case .elevated:
            content
                .background {
                    if cardBlur > 0.5 {
                        shape.fill(effectiveMaterial)
                            .overlay(shape.fill(surfaceColor.opacity(cardOpacity)))
                    } else {
                        shape.fill(surfaceColor.opacity(cardOpacity))
                    }
                }
                .overlay(shape.strokeBorder(borderWidth > 0 ? borderColor.opacity(0.75) : .clear, lineWidth: borderWidth))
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
            content
                .background(cardBlur >= 14 ? .thinMaterial : .ultraThinMaterial, in: shape)
                .background(surfaceColor.opacity(min(0.85, cardOpacity * (colorScheme == .dark ? 0.24 : 0.36))), in: shape)
                .overlay(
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
                )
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
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let _ = themeManager.revision
        let effective = themeManager.effectiveTheme
        let sidebar = effective.sidebar
        let radius = InterfaceMetrics.cardRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        if !sidebar.useIndependentStyle {
            content.featureCardStyle()
        } else {
            let startHex = (colorScheme == .dark ? sidebar.darkBackgroundHex : sidebar.lightBackgroundHex)
                ?? (colorScheme == .dark ? effective.dark.accent : effective.light.accent)
            let endHex = colorScheme == .dark ? sidebar.darkGradientEndHex : sidebar.lightGradientEndHex
            let startColor = Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: startHex, fallback: .systemBlue))
            let endColor = endHex.flatMap { $0.isEmpty ? nil : Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) }
            let opacity = min(1.0, max(0.2, sidebar.opacity))
            let blur = min(24.0, max(0.0, sidebar.blur))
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
                    shape.strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.28), lineWidth: 1)
                )
                .shadow(
                    color: startColor.opacity(colorScheme == .dark ? 0.30 : 0.18),
                    radius: 14,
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
            .font(.system(size: 13))
            .tint(FeaturePalette.accent)
            .buttonStyle(SettingsActionStyle())
            .background(SettingsBackdrop())
            .clipShape(RoundedRectangle(cornerRadius: InterfaceMetrics.panelRadius))
            .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.panelRadius).strokeBorder(FeaturePalette.border))
    }
}

public extension View {
    func featurePanelStyle() -> some View { modifier(FeaturePanelModifier()) }
    func featureCardStyle() -> some View { modifier(FeatureCardModifier()) }
    func sidebarSurfaceStyle() -> some View { modifier(SidebarSurfaceModifier()) }
}
