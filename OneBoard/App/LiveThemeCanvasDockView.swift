import AppKit
import OneBoardCore
import OneBoardDesignSystem
import SwiftUI
import UniformTypeIdentifiers

private struct LiveCanvasSizeKey: EnvironmentKey {
    static let defaultValue: CGSize = .zero
}

extension EnvironmentValues {
    var liveCanvasSize: CGSize {
        get { self[LiveCanvasSizeKey.self] }
        set { self[LiveCanvasSizeKey.self] = newValue }
    }
}

enum LiveCanvasDockTab: String, CaseIterable, Identifiable {
    case properties = "属性"
    case css = "CSS 代码"
    var id: String { rawValue }
}

enum LiveCanvasNode: String, CaseIterable, Identifiable {
    case background = "background"
    case sidebar = "sidebar"
    case card = "card"
    case controls = "controls"
    case typography = "typography"
    case icon = "icon"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .background: return L10n.tr("背景")
        case .sidebar: return L10n.tr("侧栏")
        case .card: return L10n.tr("卡片")
        case .controls: return L10n.tr("控件")
        case .typography: return L10n.tr("字体")
        case .icon: return L10n.tr("图标")
        }
    }

    var symbol: String {
        switch self {
        case .background: return "macwindow"
        case .sidebar: return "sidebar.left"
        case .card: return "rectangle.on.rectangle"
        case .controls: return "slider.horizontal.3"
        case .typography: return "textformat"
        case .icon: return "app.badge"
        }
    }

    var scopeHint: String {
        switch self {
        case .background: return L10n.tr("配置窗口底色、渐变、壁纸以及角落装饰贴图挂件。")
        case .sidebar: return L10n.tr("调整侧栏位置与宽度，并可开启独立底色、渐变、文字色与选中条样式。")
        case .card: return L10n.tr("像素级控制卡片圆角、边框、透明度、模糊度、阴影以及内外留白。")
        case .controls: return L10n.tr("控制主要按钮的风格、形状、大小、颜色，以及开关与滑块的强调色。")
        case .typography: return L10n.tr("设置全局字体风格、字号比例以及主副文字颜色。")
        case .icon: return L10n.tr("统一设置图标形状与配色，或逐项替换为图片、Emoji、SF Symbol。")
        }
    }
}

/// 安全切换系统光标的辅助修饰器（避免 SwiftUI 悬停栈不匹配）。
private struct CursorHoverModifier: ViewModifier {
    let cursor: NSCursor
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                if hovering && !isHovering {
                    isHovering = true
                    cursor.push()
                } else if !hovering && isHovering {
                    isHovering = false
                    NSCursor.pop()
                }
            }
            .onDisappear {
                if isHovering {
                    isHovering = false
                    NSCursor.pop()
                }
            }
    }
}

/// 带 −/+ 单步微调、精确数值显示与单项重置的检查器滑块行。
private struct InspectorSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let defaultValue: Double
    let format: (Double) -> String

    private var canReset: Bool {
        abs(value - defaultValue) > max(0.001, step * 0.25)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 11.5))
                Spacer()
                if canReset {
                    Button {
                        value = defaultValue
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("重置为默认值"))
                }
                Text(format(value))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 38, alignment: .trailing)
            }
            HStack(spacing: 6) {
                stepperButton(systemImage: "minus", enabled: value > range.lowerBound + 0.0001) {
                    value = max(range.lowerBound, ((value - step) / step).rounded() * step)
                }
                Slider(value: $value, in: range, step: step)
                stepperButton(systemImage: "plus", enabled: value < range.upperBound - 0.0001) {
                    value = min(range.upperBound, ((value + step) / step).rounded() * step)
                }
            }
        }
    }

    private func stepperButton(systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .bold))
                .frame(width: 18, height: 18)
                .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
                .background(SettingsPalette.hover.opacity(0.75), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// 可折叠检查器分组卡片（基础项默认展开，进阶精调默认折叠）。
private struct InspectorCollapsibleSection<Content: View>: View {
    let title: String
    @State private var isExpanded: Bool
    @ViewBuilder let content: Content

    init(_ title: String, defaultExpanded: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self._isExpanded = State(initialValue: defaultExpanded)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().opacity(0.35).padding(.horizontal, 10)
                VStack(alignment: .leading, spacing: 10) {
                    content
                }
                .padding(10)
            }
        }
        .background(SettingsPalette.hover.opacity(0.38), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(SettingsPalette.border.opacity(0.65), lineWidth: 1)
        )
    }
}

/// 真实窗口上的侧栏选中外框：支持顶部把手拖拽换位与左右缘双向调宽。
struct LiveCanvasSidebarSelectionOverlay: View {
    let sidebarPosition: OneBoardSidebarPosition
    let width: Double
    let onWidthChange: (Double) -> Void
    let onDragDockChanged: (CGPoint) -> Void
    let onDragDockEnded: (CGPoint) -> Void
    let onSelectSidebar: () -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)
    @State private var dragStartWidth: Double?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                .strokeBorder(figmaBlue, lineWidth: 1.5)
                .allowsHitTesting(false)

            VStack {
                HStack {
                    anchorDot.offset(x: -3, y: -3)
                    Spacer()
                    anchorDot.offset(x: 3, y: -3)
                }
                Spacer()
                HStack {
                    anchorDot.offset(x: -3, y: 3)
                    Spacer()
                    anchorDot.offset(x: 3, y: 3)
                }
            }
            .allowsHitTesting(false)

            VStack {
                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(L10n.format("侧栏 · %@px · 拖动换位", String(Int(width.rounded()))))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(figmaBlue, in: Capsule())
                    .shadow(color: figmaBlue.opacity(0.35), radius: 4, y: 1)
                    .contentShape(Capsule())
                    .modifier(CursorHoverModifier(cursor: .openHand))
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .named("LiveCanvasRoot"))
                            .onChanged { value in
                                onSelectSidebar()
                                onDragDockChanged(value.location)
                            }
                            .onEnded { value in
                                onDragDockEnded(value.location)
                            }
                    )
                    .offset(x: 8, y: -12)
                    Spacer()
                }
                Spacer()
            }

            if sidebarPosition != .top {
                HStack {
                    if sidebarPosition == .left { Spacer() }
                    resizeHandle
                        .offset(x: sidebarPosition == .left ? 3 : -3)
                    if sidebarPosition == .right { Spacer() }
                }
            }
        }
    }

    private var resizeHandle: some View {
        ZStack {
            Color.clear.frame(width: 16, height: 140)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(figmaBlue)
                .frame(width: 6, height: 42)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white, lineWidth: 1))
        }
        .contentShape(Rectangle())
        .modifier(CursorHoverModifier(cursor: .resizeLeftRight))
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    onSelectSidebar()
                    let base = dragStartWidth ?? width
                    if dragStartWidth == nil { dragStartWidth = width }
                    let delta = sidebarPosition == .right ? -Double(value.translation.width) : Double(value.translation.width)
                    let next = min(280, max(180, base + delta))
                    onWidthChange(next)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                }
        )
    }

    private var anchorDot: some View {
        Rectangle()
            .fill(Color.white)
            .overlay(Rectangle().strokeBorder(figmaBlue, lineWidth: 1.25))
            .frame(width: 6, height: 6)
    }
}

/// 顶部导航模式下的侧栏节点选中外框，支持拖回左侧或右侧。
struct LiveCanvasTopBarSelectionOverlay: View {
    let onDragDockChanged: (CGPoint) -> Void
    let onDragDockEnded: (CGPoint) -> Void
    let onSelectSidebar: () -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                .strokeBorder(figmaBlue, lineWidth: 1.5)
                .allowsHitTesting(false)

            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 8.5, weight: .bold))
                Text(L10n.tr("顶部导航 · 拖动换位"))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(figmaBlue, in: Capsule())
            .shadow(color: figmaBlue.opacity(0.35), radius: 4, y: 1)
            .contentShape(Capsule())
            .modifier(CursorHoverModifier(cursor: .openHand))
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("LiveCanvasRoot"))
                    .onChanged { value in
                        onSelectSidebar()
                        onDragDockChanged(value.location)
                    }
                    .onEnded { value in
                        onDragDockEnded(value.location)
                    }
            )
            .offset(x: 10, y: -12)
        }
    }
}

/// 选中「卡片」节点时在主内容区展示蓝色选框与悬浮快捷样式栏。
struct LiveCanvasCardSelectionOverlay: View {
    let cardStyle: OneBoardCardStyle
    let cornerStyle: OneBoardCornerStyle
    let contentLayout: OneBoardContentLayout
    let onChangeCardStyle: (OneBoardCardStyle) -> Void
    let onChangeContentLayout: (OneBoardContentLayout) -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                .strokeBorder(figmaBlue.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .allowsHitTesting(false)

            HStack(spacing: 6) {
                Text("\(L10n.tr("卡片")) · \(cardStyle.localizedTitle) · \(Int(InterfaceMetrics.cardRadius))px")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(figmaBlue, in: Capsule())

                Spacer()

                HStack(spacing: 3) {
                    ForEach(OneBoardCardStyle.allCases) { style in
                        Button(style.localizedTitle) {
                            onChangeCardStyle(style)
                        }
                        .font(.system(size: 10.5, weight: cardStyle == style ? .semibold : .medium))
                        .foregroundStyle(cardStyle == style ? Color.white : Color.primary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            cardStyle == style ? figmaBlue : Color.clear,
                            in: Capsule()
                        )
                        .buttonStyle(.plain)
                    }

                    Divider().frame(height: 12).padding(.horizontal, 2)

                    Button(contentLayout == .singleColumn ? L10n.tr("单列") : L10n.tr("双列")) {
                        onChangeContentLayout(contentLayout == .singleColumn ? .twoColumn : .singleColumn)
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(figmaBlue)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(figmaBlue.opacity(0.12), in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(3)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(figmaBlue.opacity(0.35), lineWidth: 1))
                .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
            }
            .padding(.horizontal, 22)
            .offset(y: -11)
        }
    }
}

/// 选中「背景」节点时在窗口外框展示蓝色选中标记。
struct LiveCanvasWindowSelectionOverlay: View {
    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(figmaBlue.opacity(0.85), lineWidth: 2)
                .padding(4)
                .allowsHitTesting(false)

            Text(L10n.tr("窗口背景"))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(figmaBlue, in: Capsule())
                .padding(.leading, 14)
                .padding(.top, 10)
                .allowsHitTesting(false)
        }
    }
}

/// 在选择模式下拦截主内容区真实控件点击，同时保留滚轮滚动与悬停/点击坐标采集。
struct LiveCanvasHitInterceptorView: NSViewRepresentable {
    let onHoverPoint: (CGPoint?) -> Void
    let onClickPoint: (CGPoint) -> Void

    func makeNSView(context: Context) -> InterceptorNSView {
        let view = InterceptorNSView()
        view.onHoverPoint = onHoverPoint
        view.onClickPoint = onClickPoint
        return view
    }

    func updateNSView(_ nsView: InterceptorNSView, context: Context) {
        nsView.onHoverPoint = onHoverPoint
        nsView.onClickPoint = onClickPoint
    }

    final class InterceptorNSView: NSView {
        var onHoverPoint: ((CGPoint?) -> Void)?
        var onClickPoint: ((CGPoint) -> Void)?
        private var trackingAreaRef: NSTrackingArea?

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { false }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingAreaRef {
                removeTrackingArea(trackingAreaRef)
            }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingAreaRef = area
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            onClickPoint?(point)
        }

        override func mouseUp(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            onClickPoint?(point)
        }

        override func mouseMoved(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            onHoverPoint?(point)
        }

        override func mouseExited(with event: NSEvent) {
            onHoverPoint?(nil)
        }

        override func scrollWheel(with event: NSEvent) {
            // 将滚轮事件透传给底层设置页的 NSScrollView，确保选择模式下仍可滚动查看整页卡片。
            if let scrollView = findUnderlyingScrollView(for: event) {
                scrollView.scrollWheel(with: event)
            } else {
                nextResponder?.scrollWheel(with: event)
            }
        }

        private func findUnderlyingScrollView(for event: NSEvent) -> NSScrollView? {
            guard let contentView = window?.contentView else { return nil }
            let winPoint = event.locationInWindow
            return deepestScrollView(in: contentView, windowPoint: winPoint)
        }

        private func deepestScrollView(in view: NSView, windowPoint: NSPoint) -> NSScrollView? {
            guard view !== self, !view.isHidden else { return nil }
            let local = view.convert(windowPoint, from: nil)
            guard view.bounds.contains(local) else { return nil }
            for subview in view.subviews.reversed() {
                if let match = deepestScrollView(in: subview, windowPoint: windowPoint) {
                    return match
                }
            }
            return view as? NSScrollView
        }
    }
}

/// 细粒度 UI 单元的悬停虚线框与选中实线框叠加层。
struct LiveCanvasFineSelectionOverlay: View {
    let hoveredTarget: LiveCanvasTargetFrame?
    let selectedTarget: LiveCanvasTargetFrame?

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let hovered = hoveredTarget, hovered.id != selectedTarget?.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(figmaBlue.opacity(0.65), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    .frame(width: max(8, hovered.rect.width), height: max(8, hovered.rect.height))
                    .position(x: hovered.rect.midX, y: hovered.rect.midY)

                Text(hovered.label)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(figmaBlue.opacity(0.85), in: Capsule())
                    .position(x: max(36, hovered.rect.minX + 36), y: max(12, hovered.rect.minY - 10))
            }

            if let selected = selectedTarget {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(figmaBlue, lineWidth: 1.6)
                    .frame(width: max(8, selected.rect.width), height: max(8, selected.rect.height))
                    .position(x: selected.rect.midX, y: selected.rect.midY)

                Text(selected.label)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(figmaBlue, in: Capsule())
                    .shadow(color: figmaBlue.opacity(0.32), radius: 3, y: 1)
                    .position(x: max(40, selected.rect.minX + 40), y: max(12, selected.rect.minY - 11))
            }
        }
        .allowsHitTesting(false)
    }
}

/// 画布顶部悬浮模式切换条：支持在「选择模式（拦截点击）」与「临时交互」之间切换。
struct LiveCanvasTopToolbarPill: View {
    @Binding var isInteractiveMode: Bool
    let selectedElementLabel: String?

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                modeButton(title: L10n.tr("选择模式"), icon: "cursorarrow", active: !isInteractiveMode) {
                    isInteractiveMode = false
                }
                modeButton(title: L10n.tr("临时交互"), icon: "hand.tap", active: isInteractiveMode) {
                    isInteractiveMode = true
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.06), in: Capsule())

            if !isInteractiveMode {
                Divider().frame(height: 14)
                Text(selectedElementLabel ?? L10n.tr("点选界面元素"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(isInteractiveMode ? Color.orange.opacity(0.55) : figmaBlue.opacity(0.38), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 3)
    }

    private func modeButton(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? Color.white : Color.primary.opacity(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(active ? (isInteractiveMode ? Color.orange : figmaBlue) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 停靠在真实画布右侧的 Figma Inspector 风格属性检查器与实时 CSS 覆写面板。
struct LiveThemeCanvasDockView: View {
    @ObservedObject private var themeManager = OneBoardThemeManager.shared
    let allPageDescriptors: [SettingsPageDescriptor]
    @Binding var selectedNode: LiveCanvasNode
    var selectedElementLabel: String? = nil
    let onClose: () -> Void

    @State private var dockTab: LiveCanvasDockTab = .properties
    @State private var draft: OneBoardThemeDefinition = OneBoardThemePresets.defaultNeutral
    @State private var editingDarkPalette = false
    @State private var cssText: String = ""
    @State private var diagnostics: [OneBoardCSSDiagnostic] = []
    @State private var suppressCSSSync = false
    @State private var cssDebounceTask: Task<Void, Never>?
    @State private var activeIconTarget: IconTargetItem?
    @State private var statusBanner: String?
    @State private var statusIsError = false
    @Environment(\.colorScheme) private var colorScheme

    private struct IconTargetItem: Identifiable, Hashable {
        let id: String
        let title: String
        let defaultSymbol: String
        let defaultColor: Color
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.45)

            SettingsSegmentedPicker(
                selection: $dockTab,
                options: LiveCanvasDockTab.allCases.map { SettingsPickerOption($0, L10n.tr($0.rawValue)) },
                compact: true
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.45)

            if dockTab == .properties {
                propertiesPane
            } else {
                cssEditorPane
            }

            Divider().opacity(0.45)
            footerBar
        }
        .frame(width: 344)
        .background(SettingsPalette.resolved(\.surface, colorScheme: colorScheme, fallback: .windowBackgroundColor))
        .overlay(alignment: .leading) {
            Rectangle().fill(SettingsPalette.resolved(\.border, colorScheme: colorScheme, fallback: .separatorColor)).frame(width: 1)
        }
        .onAppear {
            let base = themeManager.effectiveTheme
            draft = base
            themeManager.beginEditingDraft(basedOn: base)
            cssText = OneBoardCSSCompiler.serialize(base)
            editingDarkPalette = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        .onChange(of: themeManager.draftTheme) { _, externalDraft in
            if let externalDraft, externalDraft != draft {
                draft = externalDraft
            }
        }
        .onChange(of: draft) { _, newValue in
            themeManager.updateDraft(newValue)
            if !suppressCSSSync {
                cssText = OneBoardCSSCompiler.serialize(newValue)
                diagnostics = []
            }
        }
        .popover(item: $activeIconTarget) { target in
            DockIconPickerPopover(
                title: target.title,
                currentSpec: draft.customIcons[target.id],
                onSelectSymbol: { symbol, colorHex in
                    draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .sfSymbol, value: symbol, colorHex: colorHex)
                    activeIconTarget = nil
                },
                onSelectEmoji: { emoji, colorHex in
                    draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .emoji, value: emoji, colorHex: colorHex)
                    activeIconTarget = nil
                },
                onUpdateColor: { colorHex in
                    if var existing = draft.customIcons[target.id] {
                        existing.colorHex = colorHex
                        draft.customIcons[target.id] = existing
                    } else {
                        draft.customIcons[target.id] = OneBoardCustomIconSpec(kind: .sfSymbol, value: target.defaultSymbol, colorHex: colorHex)
                    }
                },
                onPickImage: {
                    pickCustomIconImage(for: target.id)
                },
                onReset: {
                    draft.customIcons.removeValue(forKey: target.id)
                    activeIconTarget = nil
                }
            )
        }
    }

    private var headerBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 0.05, green: 0.60, blue: 1.0)).frame(width: 7, height: 7)
                Text(L10n.tr("主题画布"))
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                SettingsSegmentedPicker(
                    selection: $editingDarkPalette,
                    options: [
                        SettingsPickerOption(false, L10n.tr("浅色")),
                        SettingsPickerOption(true, L10n.tr("深色")),
                    ],
                    compact: true
                )
                .onChange(of: editingDarkPalette) { _, isDark in
                    NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
                }
            }

            TextField(L10n.tr("主题名称"), text: $draft.name)
                .textFieldStyle(.roundedBorder)
        }
        .padding(12)
    }

    private var propertiesPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let label = selectedElementLabel, !label.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "scope")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.05, green: 0.60, blue: 1.0))
                        Text(L10n.format("已选中：%@", label))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.05, green: 0.60, blue: 1.0).opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                nodeSelectorSection

                switch selectedNode {
                case .background:
                    backgroundNodeSection
                case .sidebar:
                    sidebarNodeSection
                case .card:
                    cardNodeSection
                case .controls:
                    controlsNodeSection
                case .typography:
                    typographyNodeSection
                case .icon:
                    iconNodeSection
                }
            }
            .padding(12)
        }
        .hideAppKitScrollIndicators()
    }

    // MARK: - 6 分区节点选择器 (3×2)

    private var nodeSelectorSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                ForEach(LiveCanvasNode.allCases) { node in
                    let isSelected = selectedNode == node
                    Button {
                        selectedNode = node
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: node.symbol)
                                .font(.system(size: 11.5, weight: .medium))
                            Text(node.title)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .background(
                            isSelected ? SettingsPalette.accent : SettingsPalette.hover.opacity(0.65),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(selectedNode.scopeHint)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    // MARK: - 1. 背景与贴图挂件

    private var backgroundNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorCollapsibleSection(L10n.tr("背景与底色"), defaultExpanded: true) {
                SettingsDropdownPicker(
                    title: L10n.tr("背景类型"),
                    selection: $draft.background.kind,
                    options: OneBoardBackgroundKind.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    width: 130,
                    compact: true
                )

                colorRow(L10n.tr("画布底色"), hex: paletteBinding(\.canvas))

                if draft.background.kind == .gradient {
                    colorRow(
                        L10n.tr("渐变起始色"),
                        hex: Binding(
                            get: { editingDarkPalette ? (draft.background.darkGradientStartHex ?? draft.dark.canvas) : (draft.background.lightGradientStartHex ?? draft.light.canvas) },
                            set: { if editingDarkPalette { draft.background.darkGradientStartHex = $0 } else { draft.background.lightGradientStartHex = $0 } }
                        )
                    )
                    colorRow(
                        L10n.tr("渐变结束色"),
                        hex: Binding(
                            get: { editingDarkPalette ? (draft.background.darkGradientEndHex ?? draft.dark.surface) : (draft.background.lightGradientEndHex ?? draft.light.surface) },
                            set: { if editingDarkPalette { draft.background.darkGradientEndHex = $0 } else { draft.background.lightGradientEndHex = $0 } }
                        )
                    )
                    InspectorSliderRow(
                        title: L10n.tr("渐变角度"),
                        value: $draft.background.gradientAngle,
                        range: 0...360,
                        step: 15,
                        defaultValue: 135,
                        format: { "\(Int($0.rounded()))°" }
                    )
                } else if draft.background.kind == .wallpaper {
                    HStack(spacing: 6) {
                        Button(L10n.tr("选择壁纸图片…")) { pickWallpaperImage() }.controlSize(.small)
                        if draft.background.wallpaperRelativePath != nil {
                            Button(L10n.tr("清除")) { draft.background.wallpaperRelativePath = nil }.controlSize(.small)
                        }
                    }
                    InspectorSliderRow(
                        title: L10n.tr("壁纸模糊"),
                        value: $draft.background.wallpaperBlur,
                        range: 0...40,
                        step: 1,
                        defaultValue: 16,
                        format: { "\(Int($0.rounded()))px" }
                    )
                    InspectorSliderRow(
                        title: L10n.tr("蒙层浓度"),
                        value: $draft.background.wallpaperDimOpacity,
                        range: 0...0.85,
                        step: 0.05,
                        defaultValue: 0.25,
                        format: { "\(Int(($0 * 100).rounded()))%" }
                    )
                }

                accentPaletteGeneratorSection
            }

            InspectorCollapsibleSection(L10n.tr("装饰贴图挂件"), defaultExpanded: true) {
                HStack(spacing: 6) {
                    Button(L10n.tr("上传贴图 (PNG)…")) { pickMascotImage() }.controlSize(.small)
                    if draft.background.mascotRelativePath != nil {
                        Button(L10n.tr("移除挂件")) { draft.background.mascotRelativePath = nil }.controlSize(.small)
                    }
                    Spacer()
                }

                if draft.background.mascotRelativePath != nil {
                    SettingsDropdownPicker(
                        title: L10n.tr("挂件位置"),
                        selection: $draft.background.mascotPlacement,
                        options: OneBoardMascotPlacement.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 120,
                        compact: true
                    )

                    InspectorSliderRow(
                        title: L10n.tr("挂件尺寸"),
                        value: $draft.background.mascotSize,
                        range: 60...280,
                        step: 5,
                        defaultValue: 140,
                        format: { "\(Int($0.rounded()))px" }
                    )

                    InspectorSliderRow(
                        title: L10n.tr("透明度"),
                        value: $draft.background.mascotOpacity,
                        range: 0.1...1.0,
                        step: 0.05,
                        defaultValue: 0.9,
                        format: { "\(Int(($0 * 100).rounded()))%" }
                    )

                    InspectorSliderRow(
                        title: L10n.tr("边距微调"),
                        value: $draft.background.mascotOffsetX,
                        range: 0...48,
                        step: 2,
                        defaultValue: 12,
                        format: { "\(Int($0.rounded()))px" }
                    )
                } else {
                    Text(L10n.tr("支持上传透明背景角色/插画 PNG 挂载到窗口角落或侧栏底部，全程鼠标透传不遮挡操作。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - 2. 侧栏独立外观

    private var sidebarNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorCollapsibleSection(L10n.tr("位置与尺寸"), defaultExpanded: true) {
                SettingsSegmentedPicker(
                    title: L10n.tr("侧栏位置"),
                    selection: $draft.layout.sidebarPosition,
                    options: OneBoardSidebarPosition.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )

                if draft.layout.sidebarPosition != .top {
                    InspectorSliderRow(
                        title: L10n.tr("侧栏宽度"),
                        value: $draft.layout.sidebarWidth,
                        range: 180...280,
                        step: 2,
                        defaultValue: 224,
                        format: { "\(Int($0.rounded()))px" }
                    )
                }

                tipBanner(L10n.tr("提示：直接拖动左侧画布中侧栏左上角的蓝色把手，即可放置到左、顶、右侧；拖动边缘蓝条可调整宽度。"))
            }

            InspectorCollapsibleSection(L10n.tr("独立侧栏外观"), defaultExpanded: true) {
                Toggle(L10n.tr("启用独立侧栏配色"), isOn: $draft.sidebar.useIndependentStyle)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))

                if draft.sidebar.useIndependentStyle {
                    colorRow(
                        L10n.tr("侧栏底色"),
                        hex: Binding(
                            get: {
                                editingDarkPalette
                                    ? (draft.sidebar.darkBackgroundHex ?? draft.dark.accent)
                                    : (draft.sidebar.lightBackgroundHex ?? draft.light.accent)
                            },
                            set: {
                                if editingDarkPalette { draft.sidebar.darkBackgroundHex = $0 }
                                else { draft.sidebar.lightBackgroundHex = $0 }
                            }
                        )
                    )

                    colorRow(
                        L10n.tr("侧栏文字色"),
                        hex: Binding(
                            get: {
                                editingDarkPalette
                                    ? (draft.sidebar.darkTextHex ?? "#FFFFFF")
                                    : (draft.sidebar.lightTextHex ?? "#FFFFFF")
                            },
                            set: {
                                if editingDarkPalette { draft.sidebar.darkTextHex = $0 }
                                else { draft.sidebar.lightTextHex = $0 }
                            }
                        )
                    )

                    SettingsDropdownPicker(
                        title: L10n.tr("选中条风格"),
                        selection: $draft.sidebar.activeItemStyle,
                        options: OneBoardSidebarActiveStyle.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                        width: 120,
                        compact: true
                    )
                }
            }

            if draft.sidebar.useIndependentStyle {
                InspectorCollapsibleSection(L10n.tr("渐变、模糊与选中强调色"), defaultExpanded: false) {
                    Toggle(L10n.tr("启用纵向渐变"), isOn: Binding(
                        get: {
                            let hex = editingDarkPalette ? draft.sidebar.darkGradientEndHex : draft.sidebar.lightGradientEndHex
                            return hex != nil
                        },
                        set: { enabled in
                            let fallback = editingDarkPalette ? "#0E4F78" : "#007CC2"
                            if editingDarkPalette {
                                draft.sidebar.darkGradientEndHex = enabled ? fallback : nil
                            } else {
                                draft.sidebar.lightGradientEndHex = enabled ? fallback : nil
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 11.5))

                    if (editingDarkPalette ? draft.sidebar.darkGradientEndHex : draft.sidebar.lightGradientEndHex) != nil {
                        colorRow(
                            L10n.tr("渐变尾色"),
                            hex: Binding(
                                get: {
                                    editingDarkPalette
                                        ? (draft.sidebar.darkGradientEndHex ?? "#0E4F78")
                                        : (draft.sidebar.lightGradientEndHex ?? "#007CC2")
                                },
                                set: {
                                    if editingDarkPalette { draft.sidebar.darkGradientEndHex = $0 }
                                    else { draft.sidebar.lightGradientEndHex = $0 }
                                }
                            )
                        )
                    }

                    InspectorSliderRow(
                        title: L10n.tr("底色透明度"),
                        value: $draft.sidebar.opacity,
                        range: 0.2...1.0,
                        step: 0.05,
                        defaultValue: 1.0,
                        format: { "\(Int(($0 * 100).rounded()))%" }
                    )

                    InspectorSliderRow(
                        title: L10n.tr("背景模糊度"),
                        value: $draft.sidebar.blur,
                        range: 0...24,
                        step: 2,
                        defaultValue: 0,
                        format: { "\(Int($0.rounded()))px" }
                    )

                    colorRow(
                        L10n.tr("选中强调色"),
                        hex: Binding(
                            get: {
                                editingDarkPalette
                                    ? (draft.sidebar.darkActiveAccentHex ?? draft.dark.accent)
                                    : (draft.sidebar.lightActiveAccentHex ?? draft.light.accent)
                            },
                            set: {
                                if editingDarkPalette { draft.sidebar.darkActiveAccentHex = $0 }
                                else { draft.sidebar.lightActiveAccentHex = $0 }
                            }
                        )
                    )
                }
            }
        }
    }

    // MARK: - 3. 卡片像素级精调

    private var cardNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            liveCardPreview

            InspectorCollapsibleSection(L10n.tr("基础外观与材质"), defaultExpanded: true) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(OneBoardCardStyle.allCases) { style in
                        let isSelected = draft.style.cardStyle == style
                        Button {
                            draft.style.cardStyle = style
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: cardStyleIcon(style)).font(.system(size: 11.5))
                                Text(style.localizedTitle).font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                Spacer()
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? SettingsPalette.accent : Color.primary)
                            .background(
                                isSelected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                let currentRadius = draft.style.cardCornerRadius ?? Double(draft.style.cornerStyle.cardRadius)
                InspectorSliderRow(
                    title: L10n.tr("卡片圆角"),
                    value: Binding(
                        get: { currentRadius },
                        set: { draft.style.cardCornerRadius = $0 }
                    ),
                    range: 0...28,
                    step: 1,
                    defaultValue: Double(draft.style.cornerStyle.cardRadius),
                    format: { "\(Int($0.rounded()))px" }
                )

                InspectorSliderRow(
                    title: L10n.tr("边框粗细"),
                    value: $draft.style.cardBorderWidth,
                    range: 0...2.5,
                    step: 0.5,
                    defaultValue: 1.0,
                    format: { String(format: "%.1fpx", $0) }
                )

                InspectorSliderRow(
                    title: L10n.tr("底色透明度"),
                    value: $draft.style.cardOpacity,
                    range: 0.2...1.0,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )

                InspectorSliderRow(
                    title: L10n.tr("背景模糊度"),
                    value: $draft.style.cardBlur,
                    range: 0...24,
                    step: 2,
                    defaultValue: 0,
                    format: { "\(Int($0.rounded()))px" }
                )

                colorRow(L10n.tr("卡片底色"), hex: paletteBinding(\.surface))
                colorRow(L10n.tr("边框线"), hex: paletteBinding(\.border), supportsOpacity: true)
            }

            InspectorCollapsibleSection(L10n.tr("阴影与排布留白"), defaultExpanded: false) {
                InspectorSliderRow(
                    title: L10n.tr("阴影强度"),
                    value: $draft.style.cardShadowOpacity,
                    range: 0...0.45,
                    step: 0.02,
                    defaultValue: 0.08,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )

                InspectorSliderRow(
                    title: L10n.tr("阴影扩散"),
                    value: $draft.style.cardShadowRadius,
                    range: 0...28,
                    step: 2,
                    defaultValue: 12,
                    format: { "\(Int($0.rounded()))px" }
                )

                colorRow(
                    L10n.tr("阴影颜色"),
                    hex: Binding(
                        get: { draft.style.cardShadowHex ?? "#0D2947" },
                        set: { draft.style.cardShadowHex = $0 }
                    )
                )

                SettingsSegmentedPicker(
                    title: L10n.tr("内容布局"),
                    selection: $draft.layout.contentLayout,
                    options: OneBoardContentLayout.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )

                SettingsSegmentedPicker(
                    title: L10n.tr("界面密度"),
                    selection: $draft.style.density,
                    options: OneBoardInterfaceDensity.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )

                InspectorSliderRow(
                    title: L10n.tr("留白缩放"),
                    value: $draft.style.cardPaddingScale,
                    range: 0.75...1.35,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )

                InspectorSliderRow(
                    title: L10n.tr("分割线透明度"),
                    value: $draft.style.cardDividerOpacity,
                    range: 0...1.0,
                    step: 0.05,
                    defaultValue: 0.45,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )

                InspectorSliderRow(
                    title: L10n.tr("卡片间距"),
                    value: $draft.style.cardSpacingScale,
                    range: 0.6...1.5,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )
            }
        }
    }

    private var liveCardPreview: some View {
        let previewSurface = Color(nsColor: OneBoardThemeColorParser.nsColor(
            fromHex: editingDarkPalette ? draft.dark.surface : draft.light.surface,
            fallback: .windowBackgroundColor
        ))
        let previewBorder = Color(nsColor: OneBoardThemeColorParser.nsColor(
            fromHex: editingDarkPalette ? draft.dark.border : draft.light.border,
            fallback: .separatorColor
        ))
        let previewCanvas = Color(nsColor: OneBoardThemeColorParser.nsColor(
            fromHex: editingDarkPalette ? draft.dark.canvas : draft.light.canvas,
            fallback: .underPageBackgroundColor
        ))
        let radius = CGFloat(draft.style.cardCornerRadius ?? Double(draft.style.cornerStyle.cardRadius))
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shadowColor: Color = {
            if let hex = draft.style.cardShadowHex, !hex.isEmpty {
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .black))
            }
            return Color(red: 0.05, green: 0.16, blue: 0.28)
        }()

        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(previewCanvas)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L10n.tr("示例设置卡片"))
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Text(L10n.tr("200 条"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Divider().opacity(0.35)
                HStack {
                    Text(L10n.tr("保留时长"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(L10n.tr("30 天"))
                        .font(.system(size: 11))
                }
            }
            .padding(12)
            .background {
                let op = min(1.0, max(0.2, draft.style.cardOpacity))
                let blur = draft.style.cardBlur
                switch draft.style.cardStyle {
                case .bordered:
                    Group {
                        if blur > 0.5 {
                            shape.fill(.thinMaterial).overlay(shape.fill(previewSurface.opacity(op)))
                        } else {
                            shape.fill(previewSurface.opacity(op))
                        }
                    }
                    .overlay(shape.strokeBorder(draft.style.cardBorderWidth > 0 ? previewBorder : .clear, lineWidth: CGFloat(draft.style.cardBorderWidth)))
                case .flat:
                    if blur > 0.5 {
                        shape.fill(.thinMaterial).overlay(shape.fill(previewSurface.opacity(op * 0.94)))
                    } else {
                        shape.fill(previewSurface.opacity(op * 0.94))
                    }
                case .elevated:
                    Group {
                        if blur > 0.5 {
                            shape.fill(.thinMaterial).overlay(shape.fill(previewSurface.opacity(op)))
                        } else {
                            shape.fill(previewSurface.opacity(op))
                        }
                    }
                    .overlay(shape.strokeBorder(draft.style.cardBorderWidth > 0 ? previewBorder.opacity(0.75) : .clear, lineWidth: CGFloat(draft.style.cardBorderWidth)))
                    .shadow(
                        color: shadowColor.opacity(draft.style.cardShadowOpacity),
                        radius: CGFloat(draft.style.cardShadowRadius * 0.65),
                        y: 3
                    )
                case .glass:
                    shape.fill(.thinMaterial)
                        .overlay(shape.fill(previewSurface.opacity(min(0.85, op * 0.34))))
                        .overlay(shape.strokeBorder(Color.white.opacity(0.45), lineWidth: max(0.5, CGFloat(draft.style.cardBorderWidth))))
                        .shadow(color: shadowColor.opacity(draft.style.cardShadowOpacity * 0.8), radius: 6, y: 2)
                }
            }
            .padding(12)
        }
        .frame(height: 92)
    }

    // MARK: - 4. 控件（按钮与开关）

    private var controlsNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(L10n.tr("保存主题")) {}
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .allowsHitTesting(false)
                Button(L10n.tr("次要操作")) {}
                    .buttonStyle(SettingsActionStyle(prominent: false))
                    .allowsHitTesting(false)
                Spacer()
                Toggle("", isOn: .constant(true))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Color(nsColor: OneBoardThemeColorParser.nsColor(
                        fromHex: draft.style.toggleAccentHex ?? (editingDarkPalette ? draft.dark.accent : draft.light.accent),
                        fallback: .systemBlue
                    )))
                    .allowsHitTesting(false)
            }
            .padding(10)
            .background(SettingsPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            InspectorCollapsibleSection(L10n.tr("按钮风格、形状与大小"), defaultExpanded: true) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(OneBoardButtonStyle.allCases) { style in
                        let isSelected = draft.style.buttonStyle == style
                        Button {
                            draft.style.buttonStyle = style
                        } label: {
                            HStack {
                                Text(style.localizedTitle)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? SettingsPalette.accent : Color.primary)
                            .background(
                                isSelected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                SettingsSegmentedPicker(
                    title: L10n.tr("按钮形状"),
                    selection: $draft.style.buttonShape,
                    options: OneBoardButtonShape.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                .onChange(of: draft.style.buttonShape) { _, newShape in
                    if newShape == .pill {
                        draft.style.buttonStyle = .pill
                    } else if draft.style.buttonStyle == .pill {
                        draft.style.buttonStyle = .filled
                    }
                }

                SettingsSegmentedPicker(
                    title: L10n.tr("按钮大小"),
                    selection: $draft.style.buttonSize,
                    options: OneBoardButtonSize.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )

                colorRow(L10n.tr("主强调色"), hex: paletteBinding(\.accent))
                colorRow(L10n.tr("按钮文字色"), hex: paletteBinding(\.onAccent))
            }

            InspectorCollapsibleSection(L10n.tr("次按钮、分段器与输入框"), defaultExpanded: false) {
                optionalColorRow(L10n.tr("次按钮底色"), hex: $draft.style.secondaryButtonBgHex, fallbackHex: editingDarkPalette ? draft.dark.hover : draft.light.hover)
                optionalColorRow(L10n.tr("次按钮边框"), hex: $draft.style.secondaryButtonBorderHex, fallbackHex: editingDarkPalette ? draft.dark.border : draft.light.border)
                optionalColorRow(L10n.tr("分段器强调色"), hex: $draft.style.segmentedAccentHex, fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent)
                optionalColorRow(L10n.tr("输入框底色"), hex: $draft.style.inputBgHex, fallbackHex: editingDarkPalette ? draft.dark.hover : draft.light.hover)
                optionalColorRow(L10n.tr("输入框聚焦框"), hex: $draft.style.inputFocusBorderHex, fallbackHex: editingDarkPalette ? draft.dark.accent : draft.light.accent)
            }

            InspectorCollapsibleSection(L10n.tr("开关与滑块强调色"), defaultExpanded: false) {
                HStack {
                    Text(L10n.tr("独立开关颜色")).font(.system(size: 11.5))
                    Spacer()
                    if draft.style.toggleAccentHex != nil {
                        Button(L10n.tr("跟随主色")) { draft.style.toggleAccentHex = nil }.controlSize(.small)
                    }
                }
                colorRow(
                    L10n.tr("开关颜色"),
                    hex: Binding(
                        get: { draft.style.toggleAccentHex ?? (editingDarkPalette ? draft.dark.accent : draft.light.accent) },
                        set: { draft.style.toggleAccentHex = $0 }
                    )
                )
                accentPaletteGeneratorSection
            }
        }
    }

    // MARK: - 5. 字体与文字颜色

    private var typographyNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("页眉标题预览"))
                    .font(.system(size: 15 * draft.style.fontScale * draft.style.pageTitleScale, weight: draft.style.headingWeightBold ? .bold : .semibold, design: draft.style.fontDesign.swiftUIDesign))
                    .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                Text(L10n.tr("分组标题"))
                    .font(.system(size: 12 * draft.style.fontScale * draft.style.sectionHeaderScale, weight: draft.style.headingWeightBold ? .bold : .semibold, design: draft.style.fontDesign.swiftUIDesign))
                    .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
                Text(L10n.tr("Aa Bb Cc · 正文示例"))
                    .font(.system(size: 12 * draft.style.fontScale, design: draft.style.fontDesign.swiftUIDesign))
                    .foregroundStyle(SettingsPalette.resolvedTextPrimary(colorScheme: colorScheme))
                Text(L10n.tr("辅助说明文字示例"))
                    .font(.system(size: 11 * draft.style.fontScale * draft.style.captionScale, design: draft.style.fontDesign.swiftUIDesign))
                    .foregroundStyle(SettingsPalette.resolvedTextSecondary(colorScheme: colorScheme))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            InspectorCollapsibleSection(L10n.tr("字体风格与比例"), defaultExpanded: true) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(OneBoardFontDesign.allCases) { design in
                        let isSelected = draft.style.fontDesign == design
                        Button {
                            draft.style.fontDesign = design
                        } label: {
                            HStack {
                                Text(design.localizedTitle)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium, design: design.swiftUIDesign))
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? SettingsPalette.accent : Color.primary)
                            .background(
                                isSelected ? SettingsPalette.accent.opacity(0.14) : SettingsPalette.hover.opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(isSelected ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                InspectorSliderRow(
                    title: L10n.tr("字号缩放"),
                    value: $draft.style.fontScale,
                    range: 0.90...1.15,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )
            }

            InspectorCollapsibleSection(L10n.tr("四级排版层级"), defaultExpanded: false) {
                Toggle(L10n.tr("标题加粗"), isOn: $draft.style.headingWeightBold)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 11.5))

                InspectorSliderRow(
                    title: L10n.tr("页眉标题缩放"),
                    value: $draft.style.pageTitleScale,
                    range: 0.85...1.30,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )

                InspectorSliderRow(
                    title: L10n.tr("分组标题缩放"),
                    value: $draft.style.sectionHeaderScale,
                    range: 0.85...1.30,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )

                InspectorSliderRow(
                    title: L10n.tr("辅助说明缩放"),
                    value: $draft.style.captionScale,
                    range: 0.85...1.25,
                    step: 0.05,
                    defaultValue: 1.0,
                    format: { "\(Int(($0 * 100).rounded()))%" }
                )
            }

            InspectorCollapsibleSection(L10n.tr("主副文字颜色"), defaultExpanded: false) {
                HStack {
                    Text(L10n.tr("自定义文字色")).font(.system(size: 11.5))
                    Spacer()
                    Button(L10n.tr("恢复默认")) {
                        if editingDarkPalette {
                            draft.dark.textPrimary = nil
                            draft.dark.textSecondary = nil
                        } else {
                            draft.light.textPrimary = nil
                            draft.light.textSecondary = nil
                        }
                    }
                    .controlSize(.small)
                }

                colorRow(
                    L10n.tr("主文字色"),
                    hex: Binding(
                        get: {
                            editingDarkPalette
                                ? (draft.dark.textPrimary ?? "#F3F4F6")
                                : (draft.light.textPrimary ?? "#111827")
                        },
                        set: {
                            if editingDarkPalette { draft.dark.textPrimary = $0 }
                            else { draft.light.textPrimary = $0 }
                        }
                    )
                )

                colorRow(
                    L10n.tr("次要文字色"),
                    hex: Binding(
                        get: {
                            editingDarkPalette
                                ? (draft.dark.textSecondary ?? "#9CA3AF")
                                : (draft.light.textSecondary ?? "#6B7280")
                        },
                        set: {
                            if editingDarkPalette { draft.dark.textSecondary = $0 }
                            else { draft.light.textSecondary = $0 }
                        }
                    )
                )
            }
        }
    }

    // MARK: - 6. 图标工坊

    private var iconNodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            InspectorCollapsibleSection(L10n.tr("全局图标形态与配色"), defaultExpanded: true) {
                SettingsSegmentedPicker(
                    title: L10n.tr("图标形态"),
                    selection: $draft.style.iconShape,
                    options: OneBoardIconShape.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    compact: true
                )
                SettingsDropdownPicker(
                    title: L10n.tr("图标配色"),
                    selection: $draft.style.iconTintMode,
                    options: OneBoardIconTintMode.allCases.map { SettingsPickerOption($0, $0.localizedTitle) },
                    width: 130,
                    compact: true
                )
                if !draft.customIcons.isEmpty {
                    HStack {
                        Spacer()
                        Button(L10n.tr("全部还原")) { draft.customIcons.removeAll() }.controlSize(.small)
                    }
                }
            }

            InspectorCollapsibleSection(L10n.tr("逐项替换入口图标"), defaultExpanded: true) {
                Text(L10n.tr("点击任意入口替换图标（支持 PNG / SVG / Emoji / SF Symbol）"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                let iconTargets: [IconTargetItem] = [
                    IconTargetItem(id: "app.menubar", title: L10n.tr("菜单栏主图标"), defaultSymbol: "square.stack.3d.up", defaultColor: SettingsPalette.accent),
                    IconTargetItem(id: "app.brand", title: L10n.tr("左上角品牌图标"), defaultSymbol: "square.stack.3d.up.fill", defaultColor: SettingsPalette.accent),
                ] + allPageDescriptors.map {
                    IconTargetItem(id: $0.id, title: $0.title, defaultSymbol: $0.systemImage, defaultColor: .indigo)
                }
                ForEach(iconTargets) { item in
                    Button {
                        activeIconTarget = item
                    } label: {
                        HStack(spacing: 8) {
                            OneBoardCustomIconView(targetID: item.id, defaultSymbol: item.defaultSymbol, defaultColor: item.defaultColor, size: 20)
                            Text(item.title).font(.system(size: 11.5)).lineLimit(1)
                            Spacer()
                            Text(draft.customIcons[item.id] != nil ? L10n.tr("已自定义") : L10n.tr("默认"))
                                .font(.system(size: 10))
                                .foregroundStyle(draft.customIcons[item.id] != nil ? SettingsPalette.accent : .secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(SettingsPalette.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var accentPaletteGeneratorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("主色一键派生"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(["#009FE8", "#385CE0", "#10A37F", "#E63946", "#7C3AED", "#DB2777"], id: \.self) { hex in
                    Button {
                        applyGeneratedPalette(from: hex)
                    } label: {
                        Circle()
                            .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue)))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                ColorPicker("", selection: accentColorBinding, supportsOpacity: false).labelsHidden()
                Button(L10n.tr("派生色板")) {
                    let hex = editingDarkPalette ? draft.dark.accent : draft.light.accent
                    applyGeneratedPalette(from: hex)
                }
                .controlSize(.small)
            }
        }
    }

    private var cssEditorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("style.css").font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                Spacer()
                Button(L10n.tr("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cssText, forType: .string)
                    showStatus(L10n.tr("已复制 CSS"), isError: false)
                }
                .controlSize(.small)
                Button(L10n.tr("导入 .css")) { importCSSAction() }.controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(0.45)

            TextEditor(text: $cssText)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .onChange(of: cssText) { _, newCSS in
                    cssDebounceTask?.cancel()
                    cssDebounceTask = Task {
                        try? await Task.sleep(for: .milliseconds(160))
                        guard !Task.isCancelled else { return }
                        let parsed = OneBoardCSSCompiler.parse(newCSS, onto: draft)
                        diagnostics = parsed.diagnostics
                        suppressCSSSync = true
                        draft = parsed.theme
                        suppressCSSSync = false
                    }
                }

            Divider().opacity(0.45)

            HStack(spacing: 6) {
                Image(systemName: diagnostics.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(diagnostics.isEmpty ? Color.green : Color.orange)
                Text(diagnostics.isEmpty
                     ? L10n.tr("CSS 语法正常，已实时应用")
                     : L10n.format("第 %@ 行：%@", String(diagnostics[0].line), diagnostics[0].message))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private var footerBar: some View {
        VStack(spacing: 8) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.system(size: 11))
                    .foregroundStyle(statusIsError ? Color.red : SettingsPalette.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                Button(L10n.tr("导出分享包…")) { exportPackageAction() }.controlSize(.small)
                Spacer()
                Button(L10n.tr("取消")) {
                    themeManager.cancelDraft()
                    AppAppearance.applySaved()
                    onClose()
                }
                .controlSize(.small)
                if !themeManager.isBuiltinTheme(draft.id) {
                    Button(L10n.tr("另存为")) { saveAction(createCopy: true) }.controlSize(.small)
                }
                Button(L10n.tr("保存主题")) {
                    saveAction(createCopy: themeManager.isBuiltinTheme(draft.id))
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .controlSize(.small)
            }
        }
        .padding(12)
    }

    // MARK: - 辅助

    private func tipBanner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsPalette.hover.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func cardStyleIcon(_ style: OneBoardCardStyle) -> String {
        switch style {
        case .bordered: return "square"
        case .flat: return "rectangle.fill"
        case .elevated: return "square.on.square"
        case .glass: return "sparkles.rectangle.stack"
        }
    }

    private var accentColorBinding: Binding<Color> {
        Binding(
            get: {
                let hex = editingDarkPalette ? draft.dark.accent : draft.light.accent
                return Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue))
            },
            set: { newColor in
                let hex = OneBoardThemeColorParser.hexString(from: NSColor(newColor))
                if editingDarkPalette { draft.dark.accent = hex }
                else { draft.light.accent = hex }
            }
        )
    }

    private func paletteBinding(_ keyPath: WritableKeyPath<OneBoardThemePaletteTokens, String>) -> Binding<String> {
        Binding(
            get: { editingDarkPalette ? draft.dark[keyPath: keyPath] : draft.light[keyPath: keyPath] },
            set: { val in
                if editingDarkPalette { draft.dark[keyPath: keyPath] = val }
                else { draft.light[keyPath: keyPath] = val }
            }
        )
    }

    private func colorRow(_ label: String, hex: Binding<String>, supportsOpacity: Bool = false) -> some View {
        HStack {
            Text(label).font(.system(size: 11.5))
            Spacer()
            Text(hex.wrappedValue)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
            ColorPicker(
                "",
                selection: Binding(
                    get: { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex.wrappedValue, fallback: .gray)) },
                    set: { hex.wrappedValue = OneBoardThemeColorParser.hexString(from: NSColor($0), includeAlpha: supportsOpacity) }
                ),
                supportsOpacity: supportsOpacity
            )
            .labelsHidden()
        }
    }

    private func optionalColorRow(_ label: String, hex: Binding<String?>, fallbackHex: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.system(size: 11.5))
                Spacer()
                if hex.wrappedValue != nil {
                    Button(L10n.tr("跟随默认")) { hex.wrappedValue = nil }.controlSize(.mini)
                }
                Text(hex.wrappedValue ?? fallbackHex)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                ColorPicker(
                    "",
                    selection: Binding(
                        get: { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex.wrappedValue ?? fallbackHex, fallback: .gray)) },
                        set: { hex.wrappedValue = OneBoardThemeColorParser.hexString(from: NSColor($0), includeAlpha: true) }
                    ),
                    supportsOpacity: true
                )
                .labelsHidden()
            }
        }
    }

    private func applyGeneratedPalette(from hex: String) {
        let generated = OneBoardPaletteGenerator.generate(fromAccentHex: hex)
        draft.light = generated.light
        draft.dark = generated.dark
        draft.background.lightGradientStartHex = generated.background.lightGradientStartHex
        draft.background.lightGradientEndHex = generated.background.lightGradientEndHex
        draft.background.darkGradientStartHex = generated.background.darkGradientStartHex
        draft.background.darkGradientEndHex = generated.background.darkGradientEndHex
    }

    private func pickWallpaperImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.title = L10n.tr("选择背景壁纸图片")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try themeManager.stageDraftWallpaper(from: url)
            draft.background.kind = .wallpaper
            draft.background.wallpaperRelativePath = rel
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func pickMascotImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .image]
        panel.allowsMultipleSelection = false
        panel.title = L10n.tr("选择装饰贴图挂件")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try themeManager.stageDraftMascotImage(from: url)
            draft.background.mascotRelativePath = rel
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func pickCustomIconImage(for targetID: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .svg, .image]
        panel.allowsMultipleSelection = false
        panel.title = L10n.tr("选择自定义图标图片")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let rel = try themeManager.stageDraftIconImage(from: url, targetID: targetID)
            draft.customIcons[targetID] = OneBoardCustomIconSpec(kind: .image, value: rel)
            activeIconTarget = nil
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func importCSSAction() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "css") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        cssText = text
    }

    private func exportPackageAction() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip, .json, UTType(filenameExtension: "css") ?? .plainText]
        panel.nameFieldStringValue = "\(draft.id).obtheme.zip"
        panel.title = L10n.tr("导出主题分享包 (.obtheme.zip)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try themeManager.exportThemePackage(themeID: nil, to: url)
            showStatus(L10n.tr("主题分享包已导出"), isError: false)
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func saveAction(createCopy: Bool) {
        do {
            _ = try themeManager.saveDraft(name: draft.name, createCopy: createCopy)
            AppAppearance.applySaved()
            onClose()
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func showStatus(_ message: String, isError: Bool) {
        statusBanner = message
        statusIsError = isError
    }
}

private struct DockIconPickerPopover: View {
    let title: String
    let currentSpec: OneBoardCustomIconSpec?
    let onSelectSymbol: (String, String?) -> Void
    let onSelectEmoji: (String, String?) -> Void
    let onUpdateColor: (String?) -> Void
    let onPickImage: () -> Void
    let onReset: () -> Void

    @State private var symbolInput = ""
    @State private var emojiInput = ""
    @State private var selectedColorHex: String?

    private let curatedSymbols = [
        "sparkles", "star.fill", "heart.fill", "bolt.fill", "flame.fill", "leaf.fill",
        "moon.stars.fill", "sun.max.fill", "cloud.fill", "paperplane.fill", "folder.fill", "doc.text.fill",
        "terminal.fill", "curlybraces", "wand.and.stars", "paintbrush.fill", "slider.horizontal.3", "gearshape.fill",
        "cpu.fill", "network", "lock.shield.fill", "keyboard.fill", "tray.full.fill", "puzzlepiece.extension.fill",
    ]
    private let curatedEmojis = ["🔔", "🚪", "🥞", "🕰️", "🎒", "✨", "🚀", "🎨", "⚡️", "🔥", "🤖", "🌙"]
    private let curatedColors = ["#009FE8", "#E63946", "#FACC15", "#EC4899", "#10A37F", "#7C3AED"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                if currentSpec != nil {
                    Button(L10n.tr("恢复默认")) { onReset() }.controlSize(.small)
                }
            }

            HStack(spacing: 5) {
                Text(L10n.tr("底色")).font(.system(size: 11)).foregroundStyle(.secondary)
                ForEach(curatedColors, id: \.self) { hex in
                    Button {
                        selectedColorHex = hex
                        onUpdateColor(hex)
                    } label: {
                        Circle()
                            .fill(Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .systemBlue)))
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle().strokeBorder(
                                    (selectedColorHex ?? currentSpec?.colorHex)?.uppercased() == hex ? Color.primary : Color.clear,
                                    lineWidth: 1.5
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                ColorPicker(
                    "",
                    selection: Binding(
                        get: {
                            Color(nsColor: OneBoardThemeColorParser.nsColor(
                                fromHex: selectedColorHex ?? currentSpec?.colorHex ?? "#009FE8",
                                fallback: .systemBlue
                            ))
                        },
                        set: { newColor in
                            let hex = OneBoardThemeColorParser.hexString(from: NSColor(newColor))
                            selectedColorHex = hex
                            onUpdateColor(hex)
                        }
                    ),
                    supportsOpacity: false
                )
                .labelsHidden()
            }

            Divider().opacity(0.4)

            HStack(spacing: 6) {
                TextField(L10n.tr("输入 SF Symbol 名称"), text: $symbolInput).textFieldStyle(.roundedBorder)
                Button(L10n.tr("应用")) {
                    let s = symbolInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty { onSelectSymbol(s, selectedColorHex ?? currentSpec?.colorHex) }
                }.controlSize(.small)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 6), spacing: 6) {
                ForEach(curatedSymbols, id: \.self) { sym in
                    Button { onSelectSymbol(sym, selectedColorHex ?? currentSpec?.colorHex) } label: {
                        Image(systemName: sym).font(.system(size: 12)).frame(width: 24, height: 24)
                            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            Divider().opacity(0.4)
            HStack(spacing: 6) {
                TextField(L10n.tr("输入 Emoji"), text: $emojiInput).textFieldStyle(.roundedBorder)
                Button(L10n.tr("应用")) {
                    let e = emojiInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !e.isEmpty { onSelectEmoji(e, selectedColorHex ?? currentSpec?.colorHex) }
                }.controlSize(.small)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 6), count: 6), spacing: 6) {
                ForEach(curatedEmojis, id: \.self) { emoji in
                    Button { onSelectEmoji(emoji, selectedColorHex ?? currentSpec?.colorHex) } label: {
                        Text(emoji).font(.system(size: 14)).frame(width: 24, height: 24)
                            .background(SettingsPalette.hover, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
            Divider().opacity(0.4)
            Button(L10n.tr("选择本地图片 (PNG / SVG)…")) { onPickImage() }.frame(maxWidth: .infinity)
        }
        .padding(12)
        .frame(width: 242)
        .onAppear {
            selectedColorHex = currentSpec?.colorHex
        }
    }
}
