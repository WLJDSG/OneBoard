import AppKit
import SwiftUI

// MARK: - OneBoard Apple Notes 风格组件库

// MARK: 主按钮

public struct OneBoardPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let _ = themeManager.revision
        let resolvedStyle = themeManager.resolvedStyle
        let style = resolvedStyle.buttonStyle
        let shape = resolvedStyle.buttonShape
        let size = resolvedStyle.buttonSize
        let radius: CGFloat = style == .pill ? 999 : shape.cornerRadius
        let fg: Color = (style == .soft || style == .outlined) ? OneBoardColors.accent : SettingsPalette.onAccent
        let bg: Color = {
            switch style {
            case .filled, .pill: return OneBoardColors.accent
            case .soft: return OneBoardColors.accent.opacity(0.14)
            case .outlined: return .clear
            }
        }()
        configuration.label
            .font(.system(size: size.fontSize, weight: .medium))
            .padding(.horizontal, size.horizontalPadding)
            .frame(minHeight: size.minHeight)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(bg).opacity(configuration.isPressed ? 0.8 : (isEnabled ? 1.0 : 0.5)))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(style == .outlined ? OneBoardColors.accent.opacity(0.7) : .clear, lineWidth: 1.2)
            )
            .foregroundColor(fg)
    }
}

// MARK: 次级按钮

public struct OneBoardSecondaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(minHeight: InterfaceMetrics.controlHeight)
            .background(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius).fill(OneBoardColors.accent.opacity(configuration.isPressed ? 0.12 : 0.08)))
            .foregroundColor(OneBoardColors.accent)
    }
}

// MARK: 面板容器 — 暖白底 + 微边框 + 柔阴影

public struct OneBoardPanelModifier: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        content
            .background(OneBoardColors.panelBg)
            .clipShape(RoundedRectangle(cornerRadius: OneBoardRadius.lg))
            .overlay(RoundedRectangle(cornerRadius: OneBoardRadius.lg).stroke(OneBoardColors.panelBorder, lineWidth: 1))
            .shadow(color: OneBoardShadow.lg.color, radius: OneBoardShadow.lg.radius, x: 0, y: OneBoardShadow.lg.y)
    }
}

// MARK: Header 底线

public struct OneBoardPanelHeaderModifier: ViewModifier {
    public init() {}
    public func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .overlay(Rectangle().fill(OneBoardColors.headerBorder).frame(height: 1), alignment: .bottom)
    }
}

// MARK: 列表行

public struct OneBoardListRowModifier: ViewModifier {
    @State private var isHovered = false
    public init() {}
    public func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isHovered ? OneBoardColors.hoverBg : Color.clear)
            .onHover { isHovered = $0 }
    }
}

// MARK: 关闭按钮 — Apple Notes 风格 (24×24 圆)

public struct OneBoardCloseButton: View {
    public let action: () -> Void
    public init(action: @escaping () -> Void) { self.action = action }
    public var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24)
                .foregroundColor(OneBoardColors.textTertiary)
                .background(Circle().fill(Color.clear))
        }
        .buttonStyle(.borderless)
    }
}

// MARK: 置顶按钮

public struct OneBoardPinButton: View {
    public let isPinned: Bool
    public let action: () -> Void
    public init(isPinned: Bool, action: @escaping () -> Void) { self.isPinned = isPinned; self.action = action }
    public var body: some View {
        Button(action: action) {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24)
                .foregroundColor(isPinned ? OneBoardColors.accent : OneBoardColors.textTertiary)
        }
        .buttonStyle(.borderless)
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
