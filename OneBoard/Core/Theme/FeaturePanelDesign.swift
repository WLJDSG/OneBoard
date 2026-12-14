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
    @Environment(\.isEnabled) private var enabled

    public init(selected: Bool, horizontalPadding: CGFloat = 10) {
        self.selected = selected
        self.horizontalPadding = horizontalPadding
    }

    public func makeBody(configuration: Configuration) -> some View {
        Selection(configuration: configuration, selected: selected, horizontalPadding: horizontalPadding, enabled: enabled)
    }

    private struct Selection: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let horizontalPadding: CGFloat
        let enabled: Bool
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, horizontalPadding)
                .frame(minHeight: InterfaceMetrics.controlHeight)
                .foregroundStyle(selected ? FeaturePalette.accent : FeaturePalette.text)
                .background(selected ? FeaturePalette.accent.opacity(0.12) : hovered && enabled ? FeaturePalette.hover : .clear,
                            in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius)
                    .strokeBorder(selected ? FeaturePalette.accent.opacity(0.24) : .clear))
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

    func body(content: Content) -> some View {
        let _ = themeManager.revision
        let cardStyle = themeManager.resolvedStyle.cardStyle
        let radius = InterfaceMetrics.cardRadius
        switch cardStyle {
        case .bordered:
            content
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(FeaturePalette.border))
        case .flat:
            content
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        case .elevated:
            content
                .background(FeaturePalette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(FeaturePalette.border.opacity(0.6)))
                .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 4)
        case .glass:
            content
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .background(FeaturePalette.surface.opacity(0.45), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.22)))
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
}
