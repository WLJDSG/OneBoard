import AppKit
import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 真实窗口上的侧栏选中外框：支持顶部把手拖拽换位与左右缘双向调宽。
struct LiveCanvasSidebarSelectionOverlay: View {
    let sidebarPosition: OneBoardSidebarPosition
    let width: Double
    var showsSelectionFrame: Bool = true
    let onWidthChange: (Double) -> Void
    let onDragDockChanged: (CGPoint) -> Void
    let onDragDockEnded: (CGPoint) -> Void
    let onSelectSidebar: () -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)
    @State private var dragStartWidth: Double?

    var body: some View {
        ZStack {
            if showsSelectionFrame {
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
                        dragPill(
                            text: L10n.format("侧栏 · %@px · 拖动换位", String(Int(width.rounded())))
                        )
                        .offset(x: 8, y: -12)
                        Spacer()
                    }
                    Spacer()
                }
            } else {
                VStack {
                    Spacer()
                    dragPill(
                        text: L10n.format("拖动换位 · %@px", String(Int(width.rounded())))
                    )
                    .padding(.bottom, 6)
                }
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

    private func dragPill(text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 8.5, weight: .bold))
            Text(text)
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
    var showsSelectionFrame: Bool = true
    let onDragDockChanged: (CGPoint) -> Void
    let onDragDockEnded: (CGPoint) -> Void
    let onSelectSidebar: () -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        ZStack(alignment: .topLeading) {
            if showsSelectionFrame {
                RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius, style: .continuous)
                    .strokeBorder(figmaBlue, lineWidth: 1.5)
                    .allowsHitTesting(false)

                dragPill
                    .offset(x: 10, y: -12)
            } else {
                HStack {
                    Spacer()
                    dragPill
                        .padding(.trailing, 10)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private var dragPill: some View {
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

/// 全窗口选择模式拦截器：拦截左/右键点击、悬停采样、滚轮透传及画布快捷键（空格临时交互、⌘Z/⌘⇧Z、⌥⌘C/⌥⌘V、方向键微调、Delete、Esc）。
struct LiveCanvasHitInterceptorView: NSViewRepresentable {
    let rootOrigin: CGPoint
    let onHoverPoint: (CGPoint?, [LiveCanvasTargetFrame]) -> Void
    let onClickPoint: (CGPoint, NSEvent.ModifierFlags, Int, [LiveCanvasTargetFrame]) -> Void
    var onSpaceHeldChanged: ((Bool) -> Void)? = nil
    var onUndo: (() -> Void)? = nil
    var onRedo: (() -> Void)? = nil
    var onCopyStyle: (() -> Void)? = nil
    var onPasteStyle: (() -> Void)? = nil
    var onDeleteKey: (() -> Void)? = nil
    var onNudge: ((CGSize) -> Void)? = nil
    var onEscape: (() -> Void)? = nil
    var onScrollWheel: (() -> Void)? = nil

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
        view.onCopyStyle = onCopyStyle
        view.onPasteStyle = onPasteStyle
        view.onDeleteKey = onDeleteKey
        view.onNudge = onNudge
        view.onEscape = onEscape
        view.onScrollWheel = onScrollWheel
    }

    final class InterceptorNSView: NSView {
        var rootOrigin: CGPoint = .zero
        var onHoverPoint: ((CGPoint?, [LiveCanvasTargetFrame]) -> Void)?
        var onClickPoint: ((CGPoint, NSEvent.ModifierFlags, Int, [LiveCanvasTargetFrame]) -> Void)?
        var onSpaceHeldChanged: ((Bool) -> Void)?
        var onUndo: (() -> Void)?
        var onRedo: (() -> Void)?
        var onCopyStyle: (() -> Void)?
        var onPasteStyle: (() -> Void)?
        var onDeleteKey: (() -> Void)?
        var onNudge: ((CGSize) -> Void)?
        var onEscape: (() -> Void)?
        var onScrollWheel: (() -> Void)?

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
                // ⌥⌘C / ⌥⌘V 复制粘贴样式
                if flags.contains(.command), flags.contains(.option) {
                    if event.charactersIgnoringModifiers?.lowercased() == "c" {
                        self.onCopyStyle?()
                        return nil
                    }
                    if event.charactersIgnoringModifiers?.lowercased() == "v" {
                        self.onPasteStyle?()
                        return nil
                    }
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
            onClickPoint?(rootPoint, event.modifierFlags, event.clickCount, fallback)
        }

        override func mouseUp(with event: NSEvent) {}

        override func rightMouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let fallback = discoverPluginTargets(at: event.locationInWindow)
            let rootPoint = CGPoint(x: rootOrigin.x + point.x, y: rootOrigin.y + point.y)
            onClickPoint?(rootPoint, event.modifierFlags, 1, fallback)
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
            guard let hitElement = slotView.accessibilityHitTest(screenPoint) as AnyObject? else {
                return []
            }
            let slotID = slotView.identifier?.rawValue ?? "OneBoardPluginSlot"
            let slotBoundsWidth = slotView.bounds.width
            let slotWinRect = slotView.convert(slotView.bounds, to: nil)
            let slotLocalRect = convert(slotWinRect, from: nil)
            let slotRootRect = CGRect(
                x: rootOrigin.x + slotLocalRect.minX,
                y: rootOrigin.y + slotLocalRect.minY,
                width: slotLocalRect.width,
                height: slotLocalRect.height
            )
            let allowedSlotRect = slotRootRect.insetBy(dx: -8, dy: -8)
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
                        if let kind = mapAXRole(role, rect: rootRect, slotWidth: slotBoundsWidth),
                           allowedSlotRect.contains(rootRect),
                           (kind != .icon || (rootRect.width <= 160 && rootRect.height <= 160)) {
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
            onScrollWheel?()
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

/// 细粒度 UI 单元的悬停虚线框、同类联动虚线高亮、多选靛蓝实线框与选中标签胶囊。
struct LiveCanvasFineSelectionOverlay: View {
    let hoveredTarget: LiveCanvasTargetFrame?
    let selectedTarget: LiveCanvasTargetFrame?
    let affectedSiblingTargets: [LiveCanvasTargetFrame]
    let multiSelectedTargets: [LiveCanvasTargetFrame]
    let parentTarget: LiveCanvasTargetFrame?
    let editScope: LiveCanvasEditScope
    let hasOverride: Bool
    let onCycleScope: () -> Void
    let onSelectParent: (() -> Void)?
    let onClearOverride: () -> Void

    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        let isGlobalOnlyTarget = (selectedTarget?.kind == .windowBackground)
        let scopeColor = isGlobalOnlyTarget ? LiveCanvasEditScope.global.badgeColor : editScope.badgeColor
        ZStack(alignment: .topLeading) {
            // 同类联动高亮（L1/L2/L3 作用域下同步标出受影响的同类节点）
            ForEach(affectedSiblingTargets, id: \.id) { sibling in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(scopeColor.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(scopeColor.opacity(0.5), style: StrokeStyle(lineWidth: 1.0, dash: [4, 3]))
                    )
                    .frame(width: max(8, sibling.rect.width), height: max(8, sibling.rect.height))
                    .position(x: sibling.rect.midX, y: sibling.rect.midY)
                    .allowsHitTesting(false)
            }

            // 多选高亮框（Shift+点选）
            ForEach(multiSelectedTargets.filter { $0.id != selectedTarget?.id }, id: \.id) { extra in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.indigo.opacity(0.85), lineWidth: 1.4)
                    .frame(width: max(8, extra.rect.width), height: max(8, extra.rect.height))
                    .position(x: extra.rect.midX, y: extra.rect.midY)
                    .allowsHitTesting(false)
            }

            if let hovered = hoveredTarget, hovered.id != selectedTarget?.id {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(figmaBlue.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    .frame(width: max(8, hovered.rect.width), height: max(8, hovered.rect.height))
                    .position(x: hovered.rect.midX, y: hovered.rect.midY)
                    .allowsHitTesting(false)

                Text("\(hovered.label) · \(Int(hovered.rect.width.rounded()))×\(Int(hovered.rect.height.rounded()))")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(figmaBlue.opacity(0.9), in: Capsule())
                    .position(x: max(60, hovered.rect.minX + 60), y: max(14, hovered.rect.minY - 11))
                    .allowsHitTesting(false)
            }

            if let selected = selectedTarget {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(scopeColor, lineWidth: 1.6)
                    VStack {
                        HStack {
                            dot(color: scopeColor).offset(x: -3, y: -3)
                            Spacer()
                            dot(color: scopeColor).offset(x: 3, y: -3)
                        }
                        Spacer()
                        HStack {
                            dot(color: scopeColor).offset(x: -3, y: 3)
                            Spacer()
                            dot(color: scopeColor).offset(x: 3, y: 3)
                        }
                    }
                }
                .frame(width: max(8, selected.rect.width), height: max(8, selected.rect.height))
                .position(x: selected.rect.midX, y: selected.rect.midY)
                .allowsHitTesting(false)

                // 快捷作用域条
                HStack(spacing: 5) {
                    Text(multiSelectedTargets.count > 1
                         ? L10n.format("已选 %@ 项", String(multiSelectedTargets.count))
                         : selected.label)
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    Divider().frame(height: 10).overlay(Color.white.opacity(0.4))
                    if isGlobalOnlyTarget {
                        Text(L10n.tr("全局"))
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    } else {
                        Button(editScope.shortLabel) {
                            onCycleScope()
                        }
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(editScope == .global ? Color.white.opacity(0.92) : Color.yellow)
                        .buttonStyle(.plain)
                        .help(L10n.tr("点击切换作用域（全局 / 同类 / 本页 / 单项）"))
                    }

                    if let parentTarget, let onSelectParent {
                        Divider().frame(height: 10).overlay(Color.white.opacity(0.4))
                        Button(action: onSelectParent) {
                            Text("↑ \(parentTarget.label)")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.95))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help(L10n.tr("选中上一层父容器"))
                    }

                    if hasOverride {
                        Button(action: onClearOverride) {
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
                .background(scopeColor, in: Capsule())
                .shadow(color: Color.black.opacity(0.18), radius: 4, y: 1)
                .position(
                    x: max(84, selected.rect.minX + 84),
                    y: max(14, selected.rect.minY - 14)
                )
            }
        }
    }

    private func dot(color: Color) -> some View {
        Rectangle()
            .fill(Color.white)
            .overlay(Rectangle().strokeBorder(color, lineWidth: 1.2))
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

/// 方案 A：画布顶部独立固定细栏（非悬浮，零遮挡），左侧避让 macOS 红黄绿窗口按钮。
struct LiveCanvasTopBar: View {
    @Binding var isInteractiveMode: Bool
    @Binding var isShowingShowcase: Bool
    let isSpaceHeld: Bool
    let activePage: SettingsPageDescriptor
    let allPages: [SettingsPageDescriptor]
    let breadcrumbs: [LiveCanvasTargetFrame]
    let selectedElementID: String?
    let onSwitchPage: (String) -> Void
    let onAddStickerKind: (OneBoardCanvasSticker.Kind) -> Void
    let onSelectBreadcrumb: (LiveCanvasTargetFrame) -> Void

    @Environment(\.colorScheme) private var colorScheme
    private let figmaBlue = Color(red: 0.05, green: 0.60, blue: 1.0)

    var body: some View {
        HStack(spacing: 8) {
            // 1. 选择 / 交互模式
            HStack(spacing: 2) {
                modeButton(title: L10n.tr("选择"), icon: "cursorarrow", active: !isInteractiveMode && !isSpaceHeld, activeColor: figmaBlue) {
                    isInteractiveMode = false
                }
                modeButton(title: isSpaceHeld ? L10n.tr("交互中") : L10n.tr("交互"), icon: "hand.tap", active: isInteractiveMode || isSpaceHeld, activeColor: .orange) {
                    isInteractiveMode = true
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Divider().frame(height: 16)

            // 2. 真实页 / 样本墙
            HStack(spacing: 2) {
                modeButton(title: L10n.tr("真实页"), icon: "macwindow", active: !isShowingShowcase, activeColor: figmaBlue) {
                    isShowingShowcase = false
                }
                modeButton(title: L10n.tr("样本墙"), icon: "square.grid.2x2", active: isShowingShowcase, activeColor: .indigo) {
                    isShowingShowcase = true
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Divider().frame(height: 16)

            // 3. 快速切页器（无需退出选择模式）
            Menu {
                ForEach(allPages) { page in
                    Button {
                        isShowingShowcase = false
                        onSwitchPage(page.id)
                    } label: {
                        if page.id == activePage.id {
                            Label(page.title, systemImage: "checkmark")
                        } else {
                            Label(page.title, systemImage: page.systemImage)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: activePage.systemImage)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(figmaBlue)
                    Text(activePage.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L10n.tr("快速切换设置页面"))

            // 4. 可滚动面包屑
            if !breadcrumbs.isEmpty {
                Divider().frame(height: 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(Array(breadcrumbs.enumerated()), id: \.element.id) { index, crumb in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(.tertiary)
                            }
                            let isCurrent = crumb.id == selectedElementID
                            Button {
                                onSelectBreadcrumb(crumb)
                            } label: {
                                Text(crumb.label)
                                    .font(.system(size: 10.5, weight: isCurrent ? .semibold : .medium))
                                    .foregroundStyle(isCurrent ? figmaBlue : .secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(isCurrent ? figmaBlue.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 4)
            }

            // 5. 添加贴纸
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
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(figmaBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.leading, 78)
        .padding(.trailing, 12)
        .frame(height: 38)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) {
            SettingsPalette.resolved(\.border, colorScheme: colorScheme, fallback: .separatorColor)
                .frame(height: 1)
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
            .background(active ? activeColor : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
