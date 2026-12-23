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
}

public enum LiveCanvasElementKind: String, Hashable, Sendable {
    case windowBackground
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
    case cardRow
    case divider
    case bodyText
    case themeSwatchCard
    case button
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
        case .button, .dropdown, .toggle, .input, .segmented, .control: return 75
        case .statusBadge, .bodyText, .brandHeader, .pageHeader, .sectionHeader, .sectionFooter, .sidebarGroupHeader, .divider: return 65
        case .sidebarSearch, .sidebarItem, .themeSwatchCard: return 55
        case .cardRow: return 45
        case .settingsCard: return 35
        case .pageHeaderBar: return 25
        case .sidebarContainer: return 20
        case .windowBackground: return 10
        }
    }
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
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting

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
                        .position(
                            x: CGFloat(sticker.xRatio) * canvasSize.width,
                            y: CGFloat(sticker.yRatio) * canvasSize.height
                        )
                        .liveCanvasTarget(id: "sticker:\(sticker.id)", kind: .sticker, label: sticker.name)
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .allowsHitTesting(false)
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
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    @State private var autoID = String(UUID().uuidString.prefix(8)).lowercased()
    @ViewBuilder public var content: Content

    public init(elementID: String? = nil, canvasLabel: String? = nil, @ViewBuilder content: () -> Content) {
        self.elementID = elementID
        self.canvasLabel = canvasLabel
        self.content = content()
    }

    public var body: some View {
        let _ = themeManager.revision
        let resolvedID = elementID ?? "card:\(envPageID):\(autoID)"
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle(elementID: resolvedID)
            .liveCanvasTarget(id: resolvedID, kind: .settingsCard, label: canvasLabel ?? L10n.tr("设置卡片"))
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
        ScrollView {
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
    private func sectionCard(_ section: SectionConfiguration, sectionIndex: Int, pageID: String, density: OneBoardInterfaceDensity, style: OneBoardThemeStyleTokens) -> some View {
        let cardElementID = "card:\(pageID):\(sectionIndex)"
        let headerElementID = "sectionHeader:\(pageID):\(sectionIndex)"
        let footerElementID = "sectionFooter:\(pageID):\(sectionIndex)"
        let cardOverride = themeManager.elementOverride(for: cardElementID)
        let headerOverride = themeManager.elementOverride(for: headerElementID)
        let footerOverride = themeManager.elementOverride(for: footerElementID)
        let rowPadX = CGFloat(style.cardRowHorizontalPadding) * CGFloat(cardOverride?.paddingScale ?? 1.0)
        let rowPadY = density.rowVerticalPadding * CGFloat(style.cardRowVerticalPaddingScale) * CGFloat(cardOverride?.paddingScale ?? 1.0)
        let indexedRows = Array(section.content.enumerated())

        VStack(alignment: .leading, spacing: 10) {
            if !section.header.isEmpty {
                VStack(alignment: .leading, spacing: 6) { ForEach(section.header) { $0 } }
                    .font(OneBoardFontResolver.font(
                        size: 12 * style.fontScale * style.sectionHeaderScale * (headerOverride?.fontScale ?? 1.0),
                        weight: style.headingWeightBold ? .bold : .semibold,
                        style: style
                    ))
                    .foregroundStyle(headerOverride?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .secondaryLabelColor)) } ?? .secondary)
                    .padding(.horizontal, 4)
                    .liveCanvasTarget(id: headerElementID, kind: .sectionHeader)
            }
            SettingsCard(
                elementID: cardElementID,
                canvasLabel: L10n.format("设置卡片 #%@", String(sectionIndex + 1))
            ) {
                VStack(spacing: 0) {
                    ForEach(indexedRows, id: \.element.id) { rowIndex, row in
                        let rowElementID = "cardRow:\(pageID):\(sectionIndex):\(rowIndex)"
                        let rowOv = themeManager.elementOverride(for: rowElementID)
                        let rowCorner = CGFloat(rowOv?.cornerRadius ?? 0)
                        if rowIndex > 0 {
                            Divider()
                                .opacity(style.cardDividerOpacity)
                                .padding(.horizontal, rowPadX)
                                .overlay {
                                    Color.clear
                                        .frame(height: 8)
                                        .liveCanvasTarget(
                                            id: "divider:\(pageID):\(sectionIndex):\(rowIndex)",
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
                                    RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                                        .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: bgHex, fallback: .clear)))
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
        .shadow(
            color: Color.black.opacity(style.iconShadowOpacity),
            radius: style.iconShadowOpacity > 0.005 ? 4 : 0,
            y: style.iconShadowOpacity > 0.005 ? 1.5 : 0
        )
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
        let ratio = CGFloat(OneBoardThemeManager.currentSnapshot().style.iconCornerRatio)
        switch shape {
        case .roundedSquare:
            RoundedRectangle(cornerRadius: size * ratio, style: .continuous).fill(color)
        case .circle:
            Circle().fill(color)
        case .plainGlyph:
            Color.clear
        }
    }

    private func badgeClipShape(shape: OneBoardIconShape) -> AnyShape {
        let ratio = CGFloat(OneBoardThemeManager.currentSnapshot().style.iconCornerRatio)
        switch shape {
        case .circle:
            return AnyShape(Circle())
        case .roundedSquare, .plainGlyph:
            return AnyShape(RoundedRectangle(cornerRadius: size * ratio, style: .continuous))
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

        var body: some View {
            let _ = themeManager.revision
            let style = themeManager.resolvedStyle
            let resolvedTargetID = elementID ?? (prominent ? "control:primaryButton:\(autoID)" : "control:secondaryButton:\(autoID)")
            let ov = themeManager.elementOverride(for: resolvedTargetID)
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
            let fontSize = (buttonSize.fontSize + CGFloat(style.buttonFontSizeOffset)) * CGFloat(ov?.fontScale ?? 1.0)

            configuration.label
                .font(OneBoardFontResolver.font(size: fontSize, weight: style.buttonFontWeightBold ? .bold : .medium, style: style))
                .padding(.horizontal, buttonSize.horizontalPadding * CGFloat(ov?.paddingScale ?? 1.0))
                .frame(minHeight: buttonSize.minHeight)
                .foregroundStyle(fgColor)
                .background(bgColor, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth)
                )
                .shadow(
                    color: (prominent ? accentColor : Color.black).opacity(shadowOpacity),
                    radius: shadowOpacity > 0.005 ? 6 : 0,
                    y: shadowOpacity > 0.005 ? 2 : 0
                )
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .liveCanvasTarget(id: resolvedTargetID, kind: .button, label: prominent ? L10n.tr("主要按钮") : L10n.tr("次要按钮"))
                .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(enabled ? (configuration.isPressed ? 0.78 : (ov?.opacity ?? 1.0)) : 0.4)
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
        let style = effective.style
        let itemElementID = "sidebar:item:\(targetID ?? title)"
        let ov = themeManager.elementOverride(for: itemElementID)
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
        let fontSize = CGFloat(sidebar.itemFontSize) * CGFloat(style.fontScale) * CGFloat(ov?.fontScale ?? 1.0)
        let vertPad = compact ? 4 : CGFloat(sidebar.itemVerticalPadding) * CGFloat(ov?.paddingScale ?? 1.0)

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

        Button(action: action) {
            HStack(spacing: 9) {
                if hasCustomIcon || iconColor != nil {
                    OneBoardCustomIconView(
                        targetID: targetID,
                        defaultSymbol: icon,
                        defaultColor: iconColor ?? activeAccent,
                        size: iconSize
                    )
                    .scaleEffect(hovered && !reduceMotion ? 1.06 : 1)
                } else {
                    Image(systemName: icon)
                        .accessibilityHidden(true)
                        .font(.system(size: max(12, iconSize * 0.68), weight: .medium))
                        .frame(width: iconSize)
                }
                Text(L10n.tr(title))
                    .font(OneBoardFontResolver.font(size: fontSize, weight: selected ? .semibold : .medium, style: style))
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
            .padding(.vertical, vertPad)
            .background {
                if let ovBg = ov?.backgroundHex, !ovBg.isEmpty {
                    RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
                        .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: ovBg, fallback: .clear)))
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
            .contentShape(RoundedRectangle(cornerRadius: itemRadius))
            .opacity(ov?.opacity ?? 1.0)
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
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        ToggleBody(configuration: configuration)
    }

    private struct ToggleBody: View {
        let configuration: ToggleStyleConfiguration
        @State private var autoID = String(UUID().uuidString.prefix(6)).lowercased()
        @ObservedObject private var themeManager = OneBoardThemeManager.shared
        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            let _ = themeManager.revision
            let targetID = "control:toggle:\(autoID)"
            let ov = themeManager.elementOverride(for: targetID)
            let toggleAccent: Color = {
                if let hex = ov?.accentHex, !hex.isEmpty {
                    return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
                }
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
                    .foregroundStyle(ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? Color.primary)
                Spacer()
                Toggle(isOn: configuration.$isOn) { configuration.label }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(toggleAccent)
                    .scaleEffect(CGFloat(themeManager.resolvedStyle.toggleScale))
                    .liveCanvasTarget(id: targetID, kind: .toggle, label: L10n.tr("开关控件"))
            }
            .opacity(ov?.opacity ?? 1.0)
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

        var body: some View {
            HStack(alignment: .center, spacing: 24) {
                configuration.label
                    .font(.system(size: 13, weight: .medium))
                    .liveCanvasTarget(id: "label:\(autoLabelID)", kind: .bodyText, label: L10n.tr("设置项标签"))
                Spacer(minLength: 20)
                configuration.content.foregroundStyle(.secondary)
            }
        }
    }
}

/// 设置页和工具箱共用品牌区，支持自定义 `app.brand` 图标。
public struct WorkspaceSidebarBrand: View {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting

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
        let ov = themeManager.elementOverride(for: "sidebar:brand")
        let iconSize = CGFloat(sidebar.brandIconSize)
        let titleText = sidebar.brandTitle ?? "OneBoard"
        let brandTextColor: Color = {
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
        if sidebar.showBrandHeader || isSelecting {
            HStack(spacing: 10) {
                if themeManager.customIcon(for: "app.brand") != nil {
                    OneBoardCustomIconView(
                        targetID: "app.brand",
                        defaultSymbol: "square.stack.3d.up.fill",
                        defaultColor: SettingsPalette.accent,
                        size: iconSize
                    )
                } else if let icon = Self.appIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: iconSize, height: iconSize)
                        .clipShape(RoundedRectangle(cornerRadius: iconSize * CGFloat(style.iconCornerRatio), style: .continuous))
                } else {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: iconSize * 0.5)).foregroundStyle(SettingsPalette.onAccent)
                        .frame(width: iconSize, height: iconSize)
                        .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: iconSize * CGFloat(style.iconCornerRatio)))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(titleText)
                        .font(OneBoardFontResolver.font(size: 18 * CGFloat(ov?.fontScale ?? 1.0), weight: .bold, style: style))
                        .foregroundStyle(brandTextColor)
                }
            }
            .opacity(sidebar.showBrandHeader ? (ov?.opacity ?? 1.0) : 0.3)
            .padding(.horizontal, 12)
            .padding(.bottom, 22)
            .liveCanvasTarget(id: "sidebar:brand", kind: .brandHeader, label: L10n.tr("品牌标题"))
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
        let style = themeManager.resolvedStyle
        let dropdownRadius = CGFloat(style.dropdownCornerRadius ?? Double(InterfaceMetrics.controlRadius))
        let surfaceColor = SettingsPalette.resolvedDropdownBackground(colorScheme: colorScheme)
        let borderColor = SettingsPalette.resolvedDropdownBorder(colorScheme: colorScheme)
        let hoverColor = SettingsPalette.resolved(
            \.hover,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.055) : NSColor.black.withAlphaComponent(0.055)
        )

        return Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(OneBoardFontResolver.font(size: compact ? 11.5 : 12, weight: .medium, style: style))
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
                in: RoundedRectangle(cornerRadius: dropdownRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: dropdownRadius, style: .continuous)
                    .strokeBorder(hovered && enabled ? accentColor.opacity(0.45) : borderColor, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: dropdownRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .liveCanvasTarget(id: "control:dropdown:\(title ?? "picker")", kind: .dropdown, label: L10n.tr("下拉选择框"))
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
    @Environment(\.isLiveThemeCanvasSelecting) private var isSelecting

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
        let trackColor = SettingsPalette.resolvedSegmentedTrack(colorScheme: colorScheme)
        let borderColor = SettingsPalette.resolved(
            \.border,
            colorScheme: colorScheme,
            fallback: colorScheme == .dark ? NSColor.white.withAlphaComponent(0.09) : NSColor.black.withAlphaComponent(0.09)
        )
        let segmentedAccent = SettingsPalette.resolvedSegmentedAccent(colorScheme: colorScheme)
        let selectedTextColor = SettingsPalette.resolvedSegmentedSelectedText(colorScheme: colorScheme)
        let itemRadius = CGFloat(style.segmentedCornerRadius ?? Double(InterfaceMetrics.controlRadius))

        return HStack(spacing: 3) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(OneBoardFontResolver.font(size: compact ? 11.5 : 12, weight: selection == option.value ? .semibold : .medium, style: style))
                        .lineLimit(1)
                }
                .buttonStyle(FeatureSelectionStyle(
                    selected: selection == option.value,
                    horizontalPadding: compact ? 8 : 11,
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
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .fixedSize(horizontal: true, vertical: true)
        .liveCanvasTarget(id: "control:segmented:\(title ?? "picker")", kind: .segmented, label: L10n.tr("分段选择器"))
    }
}
