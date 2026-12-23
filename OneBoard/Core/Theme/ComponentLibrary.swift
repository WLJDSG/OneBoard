import AppKit
import OneBoardCore
import SwiftUI

// MARK: - OneBoard Apple Notes 风格组件库

// MARK: 主按钮

public struct OneBoardPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.liveCanvasPageID) private var envPageID
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let _ = themeManager.revision
        let resolvedStyle = themeManager.resolvedStyle
        let ov = themeManager.resolvedOverride(role: "primaryButton", pageID: envPageID)
        let style = resolvedStyle.buttonStyle
        let shape = resolvedStyle.buttonShape
        let size = resolvedStyle.buttonSize
        let radius: CGFloat = CGFloat(ov?.cornerRadius ?? (style == .pill ? 999 : (resolvedStyle.buttonCornerRadius ?? Double(shape.cornerRadius))))
        let accent = ov?.accentHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? OneBoardColors.accent
        let fg: Color = ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .white)) }
            ?? ((style == .soft || style == .outlined) ? accent : SettingsPalette.onAccent)
        let bg: Color = {
            if let hex = ov?.backgroundHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            }
            switch style {
            case .filled, .pill: return accent
            case .soft: return accent.opacity(0.14)
            case .outlined: return .clear
            }
        }()
        let borderWidth = CGFloat(ov?.borderWidth ?? (style == .outlined ? max(1.2, resolvedStyle.buttonBorderWidth) : resolvedStyle.buttonBorderWidth))
        let borderColor = ov?.borderColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor)) }
            ?? (style == .outlined ? accent.opacity(0.7) : .clear)
        let shadowOpacity = ov?.shadowOpacity ?? resolvedStyle.buttonShadowOpacity
        let shadowRadius = CGFloat(ov?.shadowRadius ?? (shadowOpacity > 0.005 ? 6 : 0))
        configuration.label
            .font(OneBoardFontResolver.font(size: (size.fontSize + CGFloat(resolvedStyle.buttonFontSizeOffset)) * CGFloat(ov?.fontScale ?? 1.0), weight: resolvedStyle.buttonFontWeightBold ? .bold : .medium, style: resolvedStyle))
            .padding(.horizontal, size.horizontalPadding * CGFloat(ov?.paddingScale ?? 1.0))
            .frame(minHeight: size.minHeight)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(bg).opacity(configuration.isPressed ? 0.8 : (isEnabled ? (ov?.opacity ?? 1.0) : 0.5)))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth)
            )
            .shadow(color: accent.opacity(shadowOpacity), radius: shadowOpacity > 0.005 ? shadowRadius : 0, y: shadowOpacity > 0.005 ? 2 : 0)
            .foregroundColor(fg)
            .liveCanvasTarget(id: "control:primaryBtn:\(envPageID)", kind: .primaryButton, label: L10n.tr("主要按钮"))
    }
}

// MARK: 次级按钮

public struct OneBoardSecondaryButtonStyle: ButtonStyle {
    @Environment(\.liveCanvasPageID) private var envPageID
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let _ = themeManager.revision
        let resolvedStyle = themeManager.resolvedStyle
        let ov = themeManager.resolvedOverride(role: "secondaryButton", pageID: envPageID)
        let radius = CGFloat(ov?.cornerRadius ?? resolvedStyle.buttonCornerRadius ?? Double(InterfaceMetrics.controlRadius))
        let accent = ov?.accentHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? OneBoardColors.accent
        let bg = ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .controlBackgroundColor)) }
            ?? resolvedStyle.secondaryButtonBgHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .controlBackgroundColor)) }
            ?? accent.opacity(configuration.isPressed ? 0.12 : 0.08)
        let fg = ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .labelColor)) } ?? accent
        let borderWidth = CGFloat(ov?.borderWidth ?? resolvedStyle.buttonBorderWidth)
        let borderColor = ov?.borderColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor)) }
            ?? resolvedStyle.secondaryButtonBorderHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor)) }
            ?? .clear
        configuration.label
            .font(OneBoardFontResolver.font(size: (12 + CGFloat(resolvedStyle.buttonFontSizeOffset)) * CGFloat(ov?.fontScale ?? 1.0), weight: resolvedStyle.buttonFontWeightBold ? .bold : .medium, style: resolvedStyle))
            .padding(.horizontal, 12 * CGFloat(ov?.paddingScale ?? 1.0))
            .frame(minHeight: InterfaceMetrics.controlHeight)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(bg).opacity(ov?.opacity ?? 1.0))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(borderWidth > 0 ? borderColor : .clear, lineWidth: borderWidth))
            .foregroundColor(fg)
            .liveCanvasTarget(id: "control:secondaryBtn:\(envPageID)", kind: .secondaryButton, label: L10n.tr("次要按钮"))
    }
}

// MARK: 面板容器 — 暖白底 + 微边框 + 柔阴影

public struct OneBoardPanelModifier: ViewModifier {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    public init() {}
    public func body(content: Content) -> some View {
        let _ = themeManager.revision
        let ov = themeManager.resolvedOverride(role: "subCard", pageID: envPageID)
        let radius = CGFloat(ov?.cornerRadius ?? Double(OneBoardRadius.lg))
        let bg = ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .windowBackgroundColor)) } ?? OneBoardColors.panelBg
        let border = ov?.borderColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor)) } ?? OneBoardColors.panelBorder
        let bw = CGFloat(ov?.borderWidth ?? 1.0)
        content
            .background(bg.opacity(ov?.opacity ?? 1.0))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(bw > 0 ? border : .clear, lineWidth: bw))
            .shadow(
                color: ov?.shadowOpacity.map { Color.black.opacity($0) } ?? OneBoardShadow.lg.color,
                radius: CGFloat(ov?.shadowRadius ?? Double(OneBoardShadow.lg.radius)),
                x: 0,
                y: OneBoardShadow.lg.y
            )
    }
}

// MARK: Header 底线

public struct OneBoardPanelHeaderModifier: ViewModifier {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    public init() {}
    public func body(content: Content) -> some View {
        let _ = themeManager.revision
        let ov = themeManager.resolvedOverride(role: "pageHeaderBar", pageID: envPageID)
        content
            .padding(.horizontal, 14 * CGFloat(ov?.paddingScale ?? 1.0))
            .padding(.vertical, 10 * CGFloat(ov?.paddingScale ?? 1.0))
            .background(ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? Color.clear)
            .overlay(Rectangle().fill(ov?.borderColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .separatorColor)) } ?? OneBoardColors.headerBorder).frame(height: 1), alignment: .bottom)
    }
}

// MARK: 列表行

public struct OneBoardListRowModifier: ViewModifier {
    @State private var isHovered = false
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    public init() {}
    public func body(content: Content) -> some View {
        let _ = themeManager.revision
        let ov = themeManager.resolvedOverride(role: "cardRow", pageID: envPageID)
        content
            .padding(.horizontal, 14 * CGFloat(ov?.paddingScale ?? 1.0))
            .padding(.vertical, 9 * CGFloat(ov?.paddingScale ?? 1.0))
            .background(ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? (isHovered ? OneBoardColors.hoverBg : Color.clear))
            .onHover { isHovered = $0 }
    }
}

// MARK: 关闭按钮 — Apple Notes 风格 (24×24 圆)

public struct OneBoardCloseButton: View {
    public let action: () -> Void
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    public init(action: @escaping () -> Void) { self.action = action }
    public var body: some View {
        let _ = themeManager.revision
        let ov = themeManager.resolvedOverride(elementID: "iconBtn:\(envPageID):close", role: "iconButton", pageID: envPageID)
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11 * CGFloat(ov?.fontScale ?? 1.0), weight: .medium))
                .frame(width: 24, height: 24)
                .foregroundColor(ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .tertiaryLabelColor)) } ?? OneBoardColors.textTertiary)
                .background(RoundedRectangle(cornerRadius: CGFloat(ov?.cornerRadius ?? 12), style: .continuous).fill(ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? Color.clear))
        }
        .buttonStyle(.borderless)
        .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        .liveCanvasTarget(id: "iconBtn:\(envPageID):close", kind: .iconButton, label: L10n.tr("图标按钮"))
    }
}

// MARK: 置顶按钮

public struct OneBoardPinButton: View {
    public let isPinned: Bool
    public let action: () -> Void
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    @Environment(\.liveCanvasPageID) private var envPageID
    public init(isPinned: Bool, action: @escaping () -> Void) { self.isPinned = isPinned; self.action = action }
    public var body: some View {
        let _ = themeManager.revision
        let ov = themeManager.resolvedOverride(elementID: "iconBtn:\(envPageID):pin", role: "iconButton", pageID: envPageID)
        let accent = ov?.accentHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .systemBlue)) } ?? OneBoardColors.accent
        Button(action: action) {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 11 * CGFloat(ov?.fontScale ?? 1.0), weight: .medium))
                .frame(width: 24, height: 24)
                .foregroundColor(ov?.textColorHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .tertiaryLabelColor)) } ?? (isPinned ? accent : OneBoardColors.textTertiary))
                .background(RoundedRectangle(cornerRadius: CGFloat(ov?.cornerRadius ?? 12), style: .continuous).fill(ov?.backgroundHex.flatMap { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: $0, fallback: .clear)) } ?? Color.clear))
        }
        .buttonStyle(.borderless)
        .opacity(ov?.isHidden == true ? 0.25 : (ov?.opacity ?? 1.0))
        .liveCanvasTarget(id: "iconBtn:\(envPageID):pin", kind: .iconButton, label: L10n.tr("图标按钮"))
    }
}

// MARK: 底层 AppKit 滚动条隐藏

/// 在底层 `NSScrollView` 强制隐藏滚动条并监听系统滚动条样式切换，
/// 防止外接鼠标或系统「始终显示滚动条」时让 `.scrollIndicators(.hidden)` 失效。
private struct AppKitScrollBarHider: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollBarHiderNSView {
        ScrollBarHiderNSView()
    }

    func updateNSView(_ nsView: ScrollBarHiderNSView, context: Context) {
        nsView.suppressScrollBars()
    }

    final class ScrollBarHiderNSView: NSView {
        nonisolated(unsafe) private var styleObserver: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil, styleObserver == nil {
                styleObserver = NotificationCenter.default.addObserver(
                    forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.suppressScrollBars()
                    }
                }
            } else if window == nil, let observer = styleObserver {
                NotificationCenter.default.removeObserver(observer)
                styleObserver = nil
            }
            suppressScrollBars()
            DispatchQueue.main.async { [weak self] in
                self?.suppressScrollBars()
            }
        }

        override func layout() {
            super.layout()
            suppressScrollBars()
        }

        deinit {
            if let observer = styleObserver {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func suppressScrollBars() {
            if let scrollView = enclosingScrollView {
                Self.hideScrollers(in: scrollView)
                return
            }
            guard let root = window?.contentView else { return }
            let targetRect = convert(bounds, to: root)
            guard !targetRect.isEmpty else { return }
            Self.hideMatchingScrollViews(in: root, targetRect: targetRect, root: root)
        }

        private static func hideMatchingScrollViews(in view: NSView, targetRect: NSRect, root: NSView) {
            if let scrollView = view as? NSScrollView {
                let svRect = scrollView.convert(scrollView.bounds, to: root)
                if !svRect.intersection(targetRect).isEmpty,
                   abs(svRect.minX - targetRect.minX) <= 4,
                   abs(svRect.minY - targetRect.minY) <= 4,
                   abs(svRect.width - targetRect.width) <= 4,
                   abs(svRect.height - targetRect.height) <= 4 {
                    hideScrollers(in: scrollView)
                }
            }
            for subview in view.subviews {
                hideMatchingScrollViews(in: subview, targetRect: targetRect, root: root)
            }
        }

        private static func hideScrollers(in scrollView: NSScrollView) {
            if scrollView.scrollerStyle != .overlay {
                scrollView.scrollerStyle = .overlay
            }
            if scrollView.hasVerticalScroller {
                scrollView.hasVerticalScroller = false
            }
            if scrollView.hasHorizontalScroller {
                scrollView.hasHorizontalScroller = false
            }
            scrollView.autohidesScrollers = true
            scrollView.drawsBackground = false
            scrollView.verticalScroller?.isHidden = true
            scrollView.verticalScroller?.alphaValue = 0
            scrollView.horizontalScroller?.isHidden = true
            scrollView.horizontalScroller?.alphaValue = 0
        }
    }
}

// MARK: View 扩展

public extension View {
    func oneBoardPrimaryButton() -> some View { buttonStyle(OneBoardPrimaryButtonStyle()) }
    func oneBoardSecondaryButton() -> some View { buttonStyle(OneBoardSecondaryButtonStyle()) }
    func oneBoardPanel() -> some View { modifier(OneBoardPanelModifier()) }
    func oneBoardPanelHeader() -> some View { modifier(OneBoardPanelHeaderModifier()) }
    func oneBoardListRow() -> some View { modifier(OneBoardListRowModifier()) }
    func hideAppKitScrollIndicators() -> some View { background(AppKitScrollBarHider()) }
}
