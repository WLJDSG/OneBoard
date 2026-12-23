import AppKit
import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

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
                .strokeBorder(figmaBlue.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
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

/// 全窗口选择模式拦截器：拦截左/右键点击、悬停采样、滚轮透传及画布快捷键（空格临时交互、⌘Z/⌘⇧Z、方向键微调、Delete、Esc）。
struct LiveCanvasHitInterceptorView: NSViewRepresentable {
    let rootOrigin: CGPoint
    let onHoverPoint: (CGPoint?, [LiveCanvasTargetFrame]) -> Void
    let onClickPoint: (CGPoint, NSEvent.ModifierFlags, [LiveCanvasTargetFrame]) -> Void
    var onSpaceHeldChanged: ((Bool) -> Void)? = nil
    var onUndo: (() -> Void)? = nil
    var onRedo: (() -> Void)? = nil
    var onDeleteKey: (() -> Void)? = nil
    var onNudge: ((CGSize) -> Void)? = nil
    var onEscape: (() -> Void)? = nil

    func makeNSView(context: Context) -> InterceptorNSView {
        let view = InterceptorNSView()
        applyCallbacks(to: view)
        view.installKeyMonitor()
        return view
    }

    func updateNSView(_ nsView: InterceptorNSView, context: Context) {
        applyCallbacks(to: nsView)
    }

    static func dismantleNSView(_ nsView: InterceptorNSView, coordinator: ()) {
        nsView.removeKeyMonitor()
    }

    private func applyCallbacks(to view: InterceptorNSView) {
        view.rootOrigin = rootOrigin
        view.onHoverPoint = onHoverPoint
        view.onClickPoint = onClickPoint
        view.onSpaceHeldChanged = onSpaceHeldChanged
        view.onUndo = onUndo
        view.onRedo = onRedo
        view.onDeleteKey = onDeleteKey
        view.onNudge = onNudge
        view.onEscape = onEscape
    }

    final class InterceptorNSView: NSView {
        var rootOrigin: CGPoint = .zero
        var onHoverPoint: ((CGPoint?, [LiveCanvasTargetFrame]) -> Void)?
        var onClickPoint: ((CGPoint, NSEvent.ModifierFlags, [LiveCanvasTargetFrame]) -> Void)?
        var onSpaceHeldChanged: ((Bool) -> Void)?
        var onUndo: (() -> Void)?
        var onRedo: (() -> Void)?
        var onDeleteKey: (() -> Void)?
        var onNudge: ((CGSize) -> Void)?
        var onEscape: (() -> Void)?

        private var trackingAreaRef: NSTrackingArea?
        private var keyMonitor: Any?
        private var spaceIsDown = false
        private var lastAXHoverTime: TimeInterval = 0
        private var lastAXHoverTargets: [LiveCanvasTargetFrame] = []

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { false }

        deinit {
            removeKeyMonitor()
        }

        func installKeyMonitor() {
            guard keyMonitor == nil else { return }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                // 若正在文本框/CSS 编辑器中输入，绝不抢占快捷键。
                if window.firstResponder is NSTextView {
                    return event
                }
                if event.type == .keyUp {
                    if event.keyCode == 49 && self.spaceIsDown {
                        self.spaceIsDown = false
                        self.onSpaceHeldChanged?(false)
                        return nil
                    }
                    return event
                }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                // ⌘Z / ⌘⇧Z
                if flags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" {
                    if flags.contains(.shift) {
                        self.onRedo?()
                    } else {
                        self.onUndo?()
                    }
                    return nil
                }
                switch event.keyCode {
                case 49: // Space
                    if !self.spaceIsDown {
                        self.spaceIsDown = true
                        self.onSpaceHeldChanged?(true)
                    }
                    return nil
                case 53: // Esc
                    self.onEscape?()
                    return nil
                case 51, 117: // Delete / Forward Delete
                    self.onDeleteKey?()
                    return nil
                case 123: // Left
                    let step: CGFloat = flags.contains(.shift) ? 8 : 1
                    self.onNudge?(CGSize(width: -step, height: 0))
                    return nil
                case 124: // Right
                    let step: CGFloat = flags.contains(.shift) ? 8 : 1
                    self.onNudge?(CGSize(width: step, height: 0))
                    return nil
                case 125: // Down
                    let step: CGFloat = flags.contains(.shift) ? 8 : 1
                    self.onNudge?(CGSize(width: 0, height: step))
                    return nil
                case 126: // Up
                    let step: CGFloat = flags.contains(.shift) ? 8 : 1
                    self.onNudge?(CGSize(width: 0, height: -step))
                    return nil
                default:
                    return event
                }
            }
        }

        func removeKeyMonitor() {
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
            if spaceIsDown {
                spaceIsDown = false
                onSpaceHeldChanged?(false)
            }
        }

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
            let fallback = discoverPluginTargets(at: event.locationInWindow)
            let rootPoint = CGPoint(x: rootOrigin.x + point.x, y: rootOrigin.y + point.y)
            onClickPoint?(rootPoint, event.modifierFlags, fallback)
        }

        override func mouseUp(with event: NSEvent) {}

        override func rightMouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let fallback = discoverPluginTargets(at: event.locationInWindow)
            let rootPoint = CGPoint(x: rootOrigin.x + point.x, y: rootOrigin.y + point.y)
            onClickPoint?(rootPoint, event.modifierFlags, fallback)
        }

        override func mouseMoved(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let now = CACurrentMediaTime()
            let fallback: [LiveCanvasTargetFrame]
            if now - lastAXHoverTime > 0.06 {
                lastAXHoverTime = now
                fallback = discoverPluginTargets(at: event.locationInWindow)
                lastAXHoverTargets = fallback
            } else {
                fallback = lastAXHoverTargets
            }
            let rootPoint = CGPoint(x: rootOrigin.x + point.x, y: rootOrigin.y + point.y)
            onHoverPoint?(rootPoint, fallback)
        }

        override func mouseExited(with event: NSEvent) {
            lastAXHoverTargets = []
            onHoverPoint?(nil, [])
        }

        private func discoverPluginTargets(at windowPoint: NSPoint) -> [LiveCanvasTargetFrame] {
            guard let window, let contentView = window.contentView else { return [] }
            guard let slotView = deepestPluginSlotView(in: contentView, windowPoint: windowPoint) else {
                return []
            }
            let screenPoint = window.convertPoint(toScreen: windowPoint)
            guard let hitElement = slotView.accessibilityHitTest(screenPoint) as? NSAccessibilityElement else {
                return []
            }
            let slotID = slotView.identifier?.rawValue ?? "OneBoardPluginSlot"
            let slotBoundsWidth = slotView.bounds.width
            var discovered: [LiveCanvasTargetFrame] = []
            var seenFrames: [CGRect] = []
            var cursor: AnyObject? = hitElement
            var depth = 0
            while let current = cursor, depth < 12 {
                depth += 1
                if let viewObj = current as? NSView, viewObj === slotView {
                    break
                }
                if let ax = current as? NSAccessibilityProtocol {
                    let screenFrame = ax.accessibilityFrame()
                    if screenFrame.width > 4 && screenFrame.height > 4 && screenFrame.width.isFinite && screenFrame.height.isFinite {
                        let winRect = window.convertFromScreen(screenFrame)
                        let localRect = convert(winRect, from: nil)
                        let rootRect = CGRect(
                            x: rootOrigin.x + localRect.minX,
                            y: rootOrigin.y + localRect.minY,
                            width: localRect.width,
                            height: localRect.height
                        )
                        let role = ax.accessibilityRole()?.rawValue ?? ""
                        if let kind = mapAXRole(role, rect: rootRect, slotWidth: slotBoundsWidth) {
                            let isDup = seenFrames.contains {
                                abs($0.minX - rootRect.minX) < 3 &&
                                abs($0.minY - rootRect.minY) < 3 &&
                                abs($0.width - rootRect.width) < 3 &&
                                abs($0.height - rootRect.height) < 3
                            }
                            if !isDup {
                                seenFrames.append(rootRect)
                                let rawLabel = (ax.accessibilityTitle() ?? ax.accessibilityLabel() ?? (ax.accessibilityValue() as? String) ?? "")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                let shortLabel = rawLabel.isEmpty ? kind.localizedTitle : String(rawLabel.prefix(24))
                                let frameSig = "\(Int(rootRect.minX))x\(Int(rootRect.minY))x\(Int(rootRect.width))x\(Int(rootRect.height))"
                                let targetID = "pluginAX:\(slotID):\(kind.rawValue):\(frameSig)"
                                discovered.append(LiveCanvasTargetFrame(id: targetID, kind: kind, label: shortLabel, rect: rootRect))
                            }
                        }
                    }
                    cursor = ax.accessibilityParent() as AnyObject?
                } else {
                    break
                }
            }
            return discovered
        }

        private func mapAXRole(_ role: String, rect: CGRect, slotWidth: CGFloat) -> LiveCanvasElementKind? {
            switch role {
            case NSAccessibility.Role.button.rawValue:
                return .button
            case NSAccessibility.Role.checkBox.rawValue:
                return .toggle
            case NSAccessibility.Role.textField.rawValue, NSAccessibility.Role.textArea.rawValue:
                return .input
            case NSAccessibility.Role.popUpButton.rawValue, NSAccessibility.Role.comboBox.rawValue:
                return .dropdown
            case NSAccessibility.Role.radioButton.rawValue:
                return .segmented
            case NSAccessibility.Role.staticText.rawValue:
                return .bodyText
            case NSAccessibility.Role.image.rawValue:
                return .icon
            case NSAccessibility.Role.group.rawValue:
                if rect.width >= 140 && rect.height >= 44 && rect.width < max(160, slotWidth - 4) {
                    return .settingsCard
                }
                return nil
            default:
                return nil
            }
        }

        private func deepestPluginSlotView(in view: NSView, windowPoint: NSPoint) -> NSView? {
            guard view !== self, !view.isHidden else { return nil }
            let local = view.convert(windowPoint, from: nil)
            guard view.bounds.contains(local) else { return nil }
            for subview in view.subviews.reversed() {
                if let match = deepestPluginSlotView(in: subview, windowPoint: windowPoint) {
                    return match
                }
            }
            if let ident = view.identifier?.rawValue, ident.hasPrefix("OneBoardPluginSlot:") {
                return view
            }
            return nil
        }

        override func scrollWheel(with event: NSEvent) {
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

/// 细粒度 UI 单元的悬停虚线框（带 W×H 像素标注）与选中实线框叠加层（带快捷作用域与重置）。
struct LiveCanvasFineSelectionOverlay: View {
    let hoveredTarget: LiveCanvasTargetFrame?
    let selectedTarget: LiveCanvasTargetFrame?
    let parentCardTarget: LiveCanvasTargetFrame?
    let editScope: LiveCanvasEditScope
    let hasOverride: Bool
    let onToggleScope: (LiveCanvasEditScope) -> Void
    let onSelectParentCard: (() -> Void)?
    let onClearOverride: () -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let hovered = hoveredTarget, hovered.id != selectedTarget?.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(figmaBlue.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    .frame(width: max(8, hovered.rect.width), height: max(8, hovered.rect.height))
                    .position(x: hovered.rect.midX, y: hovered.rect.midY)
                    .allowsHitTesting(false)

                Text("\(hovered.label) · \(Int(hovered.rect.width.rounded()))×\(Int(hovered.rect.height.rounded()))")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(figmaBlue.opacity(0.88), in: Capsule())
                    .position(x: max(56, hovered.rect.minX + 56), y: max(14, hovered.rect.minY - 11))
                    .allowsHitTesting(false)
            }

            if let selected = selectedTarget {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(figmaBlue, lineWidth: 1.6)
                    VStack {
                        HStack {
                            dot.offset(x: -3, y: -3)
                            Spacer()
                            dot.offset(x: 3, y: -3)
                        }
                        Spacer()
                        HStack {
                            dot.offset(x: -3, y: 3)
                            Spacer()
                            dot.offset(x: 3, y: 3)
                        }
                    }
                }
                .frame(width: max(8, selected.rect.width), height: max(8, selected.rect.height))
                .position(x: selected.rect.midX, y: selected.rect.midY)
                .allowsHitTesting(false)

                // 快捷作用域条
                HStack(spacing: 5) {
                    Text(selected.label)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    Divider().frame(height: 10).overlay(Color.white.opacity(0.4))
                    Button(editScope == .element ? L10n.tr("仅此项") : L10n.tr("全局")) {
                        onToggleScope(editScope == .element ? .global : .element)
                    }
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(editScope == .element ? Color.yellow : Color.white.opacity(0.92))
                    .buttonStyle(.plain)

                    if parentCardTarget != nil, let onSelectParentCard {
                        Divider().frame(height: 10).overlay(Color.white.opacity(0.4))
                        Button(action: onSelectParentCard) {
                            Text(L10n.tr("↑ 选卡片"))
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.95))
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("选中所属外层卡片"))
                    }

                    if hasOverride {
                        Button {
                            onClearOverride()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("还原继承"))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(editScope == .element ? Color.indigo : figmaBlue, in: Capsule())
                .shadow(color: Color.black.opacity(0.18), radius: 4, y: 1)
                .position(
                    x: max(76, selected.rect.minX + 76),
                    y: max(14, selected.rect.minY - 14)
                )
            }
        }
    }

    private var dot: some View {
        Rectangle()
            .fill(Color.white)
            .overlay(Rectangle().strokeBorder(figmaBlue, lineWidth: 1.2))
            .frame(width: 6, height: 6)
    }
}

/// 选中卡片时的 Figma 圆角直拖圆点把手（左上角内侧）。
struct LiveCanvasCardCornerHandleOverlay: View {
    let cardRect: CGRect
    let currentRadius: Double
    let onRadiusChange: (Double) -> Void

    @State private var dragStartRadius: Double?
    @State private var isDragging = false

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        let inset = max(12, CGFloat(currentRadius) + 8)
        let handlePos = CGPoint(x: cardRect.minX + inset, y: cardRect.minY + inset)

        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(figmaBlue, lineWidth: 2))
                .shadow(color: figmaBlue.opacity(0.4), radius: 3, y: 1)
                .contentShape(Circle().inset(by: -6))
                .modifier(CursorHoverModifier(cursor: .crosshair))
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if dragStartRadius == nil { dragStartRadius = currentRadius }
                            isDragging = true
                            let base = dragStartRadius ?? currentRadius
                            let diag = Double((value.translation.width + value.translation.height) * 0.5)
                            let next = min(28, max(0, (base + diag).rounded()))
                            onRadiusChange(next)
                        }
                        .onEnded { _ in
                            dragStartRadius = nil
                            isDragging = false
                        }
                )
                .position(handlePos)

            if isDragging {
                Text("R: \(Int(currentRadius.rounded()))px")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(figmaBlue, in: Capsule())
                    .position(x: handlePos.x + 36, y: max(12, handlePos.y - 16))
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 选中自由贴纸时的画布变换框：主体拖拽定位 + 50% 吸附参考线 + 四角缩放 + 顶部旋转把手 + 快捷浮动条。
struct LiveCanvasStickerTransformOverlay: View {
    let sticker: OneBoardCanvasSticker
    let canvasSize: CGSize
    let onUpdate: (OneBoardCanvasSticker) -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @State private var dragStartRatio: CGPoint?
    @State private var dragStartWidth: Double?
    @State private var snapX = false
    @State private var snapY = false

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        let center = CGPoint(x: CGFloat(sticker.xRatio) * canvasSize.width, y: CGFloat(sticker.yRatio) * canvasSize.height)
        let boxWidth = max(36, CGFloat(sticker.width))
        let boxHeight = sticker.kind == .text ? max(34, boxWidth * 0.36) : boxWidth

        ZStack {
            // 吸附参考线
            if snapX {
                Rectangle()
                    .fill(Color.pink.opacity(0.85))
                    .frame(width: 1, height: canvasSize.height)
                    .position(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                    .allowsHitTesting(false)
            }
            if snapY {
                Rectangle()
                    .fill(Color.pink.opacity(0.85))
                    .frame(width: canvasSize.width, height: 1)
                    .position(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                    .allowsHitTesting(false)
            }

            // 变换框与把手
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(sticker.isLocked ? Color.orange : figmaBlue, lineWidth: 1.5)
                    .contentShape(Rectangle())
                    .modifier(CursorHoverModifier(cursor: sticker.isLocked ? .arrow : .openHand))
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named("LiveCanvasRoot"))
                            .onChanged { value in
                                guard !sticker.isLocked, canvasSize.width > 1, canvasSize.height > 1 else { return }
                                if dragStartRatio == nil {
                                    dragStartRatio = CGPoint(x: sticker.xRatio, y: sticker.yRatio)
                                }
                                let start = dragStartRatio ?? CGPoint(x: sticker.xRatio, y: sticker.yRatio)
                                var nextX = min(1.0, max(0.0, Double(start.x) + Double(value.translation.width / canvasSize.width)))
                                var nextY = min(1.0, max(0.0, Double(start.y) + Double(value.translation.height / canvasSize.height)))
                                if abs(nextX - 0.5) * Double(canvasSize.width) < 6 {
                                    nextX = 0.5
                                    snapX = true
                                } else {
                                    snapX = false
                                }
                                if abs(nextY - 0.5) * Double(canvasSize.height) < 6 {
                                    nextY = 0.5
                                    snapY = true
                                } else {
                                    snapY = false
                                }
                                var updated = sticker
                                updated.xRatio = nextX
                                updated.yRatio = nextY
                                onUpdate(updated)
                            }
                            .onEnded { _ in
                                dragStartRatio = nil
                                snapX = false
                                snapY = false
                            }
                    )

                if !sticker.isLocked {
                    // 顶部旋转把手
                    VStack(spacing: 0) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().strokeBorder(figmaBlue, lineWidth: 1.6))
                            .gesture(
                                DragGesture(minimumDistance: 1, coordinateSpace: .named("LiveCanvasRoot"))
                                    .onChanged { value in
                                        let dx = value.location.x - center.x
                                        let dy = value.location.y - center.y
                                        var deg = Double(atan2(dy, dx) * 180 / .pi) + 90
                                        if deg > 180 { deg -= 360 }
                                        if NSEvent.modifierFlags.contains(.shift) {
                                            deg = (deg / 15.0).rounded() * 15.0
                                        }
                                        var updated = sticker
                                        updated.rotation = min(180, max(-180, deg))
                                        onUpdate(updated)
                                    }
                            )
                        Rectangle().fill(figmaBlue).frame(width: 1.5, height: 14)
                    }
                    .offset(y: -(boxHeight * 0.5 + 14))

                    // 右下角缩放把手
                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().strokeBorder(figmaBlue, lineWidth: 1.6))
                        .modifier(CursorHoverModifier(cursor: .crosshair))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if dragStartWidth == nil { dragStartWidth = sticker.width }
                                    let base = dragStartWidth ?? sticker.width
                                    let delta = Double(max(value.translation.width, value.translation.height) * 1.4)
                                    var updated = sticker
                                    updated.width = min(360, max(24, base + delta))
                                    onUpdate(updated)
                                }
                                .onEnded { _ in
                                    dragStartWidth = nil
                                }
                        )
                        .offset(x: boxWidth * 0.5, y: boxHeight * 0.5)
                }
            }
            .frame(width: boxWidth, height: boxHeight)
            .rotationEffect(.degrees(sticker.rotation))
            .position(center)

            // 悬浮快捷工具条
            HStack(spacing: 5) {
                Button(sticker.layer == .aboveContent ? L10n.tr("前景") : L10n.tr("底层")) {
                    var updated = sticker
                    updated.layer = sticker.layer == .aboveContent ? .behindContent : .aboveContent
                    onUpdate(updated)
                }
                .font(.system(size: 10, weight: .semibold))
                .buttonStyle(.plain)

                Divider().frame(height: 11)

                Button {
                    var updated = sticker
                    updated.flipHorizontal.toggle()
                    onUpdate(updated)
                } label: {
                    Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .help(L10n.tr("水平翻转"))

                Button {
                    var updated = sticker
                    updated.isLocked.toggle()
                    onUpdate(updated)
                } label: {
                    Image(systemName: sticker.isLocked ? "lock.fill" : "lock.open")
                        .font(.system(size: 10))
                        .foregroundStyle(sticker.isLocked ? Color.orange : Color.primary)
                }
                .buttonStyle(.plain)
                .help(sticker.isLocked ? L10n.tr("解锁") : L10n.tr("锁定位置"))

                Button(action: onDuplicate) {
                    Image(systemName: "plus.square.on.square").font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .help(L10n.tr("复制图层"))

                Button(action: onDelete) {
                    Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("删除图层"))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(figmaBlue.opacity(0.38), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.12), radius: 6, y: 2)
            .position(x: center.x, y: min(canvasSize.height - 22, center.y + boxHeight * 0.5 + 26))
        }
    }
}

/// 画布顶部悬浮控制条：模式切换、样本墙切换、撤销/重做、添加贴纸菜单与选中元素面包屑。
struct LiveCanvasTopToolbarPill: View {
    @Binding var isInteractiveMode: Bool
    @Binding var isShowingShowcase: Bool
    let isSpaceHeld: Bool
    let canUndo: Bool
    let canRedo: Bool
    let breadcrumbs: [LiveCanvasTargetFrame]
    let selectedElementID: String?
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onAddStickerKind: (OneBoardCanvasSticker.Kind) -> Void
    let onSelectBreadcrumb: (LiveCanvasTargetFrame) -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                HStack(spacing: 2) {
                    modeButton(title: L10n.tr("选择"), icon: "cursorarrow", active: !isInteractiveMode && !isSpaceHeld, activeColor: figmaBlue) {
                        isInteractiveMode = false
                    }
                    modeButton(title: isSpaceHeld ? L10n.tr("临时交互中") : L10n.tr("交互"), icon: "hand.tap", active: isInteractiveMode || isSpaceHeld, activeColor: .orange) {
                        isInteractiveMode = true
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06), in: Capsule())

                Divider().frame(height: 14)

                HStack(spacing: 2) {
                    modeButton(title: L10n.tr("真实页"), icon: "macwindow", active: !isShowingShowcase, activeColor: figmaBlue) {
                        isShowingShowcase = false
                    }
                    modeButton(title: L10n.tr("样本墙"), icon: "square.grid.2x2", active: isShowingShowcase, activeColor: .indigo) {
                        isShowingShowcase = true
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.06), in: Capsule())

                Divider().frame(height: 14)

                HStack(spacing: 4) {
                    Button(action: onUndo) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canUndo)
                    .opacity(canUndo ? 1 : 0.35)
                    .help(L10n.tr("撤销 (⌘Z)"))

                    Button(action: onRedo) {
                        Image(systemName: "arrow.uturn.forward")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canRedo)
                    .opacity(canRedo ? 1 : 0.35)
                    .help(L10n.tr("重做 (⌘⇧Z)"))
                }

                Divider().frame(height: 14)

                Menu {
                    Button(L10n.tr("上传图片贴纸…")) { onAddStickerKind(.image) }
                    Button(L10n.tr("添加 Emoji 贴纸")) { onAddStickerKind(.emoji) }
                    Button(L10n.tr("添加图标符号贴纸")) { onAddStickerKind(.sfSymbol) }
                    Button(L10n.tr("添加文字标签")) { onAddStickerKind(.text) }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus.circle.fill").font(.system(size: 11))
                        Text(L10n.tr("贴纸")).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(figmaBlue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder((isInteractiveMode || isSpaceHeld) ? Color.orange.opacity(0.55) : figmaBlue.opacity(0.38), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.12), radius: 10, y: 3)

            if !breadcrumbs.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.element.id) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.tertiary)
                        }
                        let isCurrent = crumb.id == selectedElementID
                        Button {
                            onSelectBreadcrumb(crumb)
                        } label: {
                            Text(crumb.label)
                                .font(.system(size: 10, weight: isCurrent ? .semibold : .medium))
                                .foregroundStyle(isCurrent ? figmaBlue : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(isCurrent ? figmaBlue.opacity(0.12) : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(SettingsPalette.border.opacity(0.7), lineWidth: 0.75))
            }
        }
    }

    private func modeButton(title: String, icon: String, active: Bool, activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? Color.white : Color.primary.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(active ? activeColor : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
