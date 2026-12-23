import AppKit
import SwiftUI

/// 标注工具栏（独立悬浮窗）
struct AnnotationToolbarView: View {
    @ObservedObject var annotationService: AnnotationService
    @ObservedObject var viewModel: AnnotationViewModel

    var onToolSelected: ((AnnotationTool) -> Void)? = nil
    let onComplete: (NSImage) -> Void
    let onSave: (NSImage) -> Void
    let onPin: (NSImage) -> Void
    let onOCR: (NSImage) -> Void
    let onTranslate: (NSImage) -> Void
    var onLongCapture: (() -> Void)? = nil
    let onClose: () -> Void
    var onDragOffset: ((CGSize) -> Void)? = nil
    var onDragEnded: (() -> Void)? = nil
    var styleBarAbove: Bool = false
    let baseImage: NSImage
    let displaySize: CGSize

    @State private var showColorPicker: Bool = false

    private let toolShortcuts: [AnnotationTool: String] = [
        .cursor: "1",
        .rectangle: "2",
        .ellipse: "3",
        .arrow: "4",
        .line: "5",
        .text: "6",
        .number: "7",
        .mosaic: "8",
        .callout: "9",
    ]

    private let quickColors: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple
    ]

    private var showsStyleBar: Bool {
        Self.showsInlineStyleControls(for: annotationService.selectedTool) || viewModel.selectedLayerID != nil
    }

    var body: some View {
        VStack(spacing: 6) {
            if styleBarAbove, showsStyleBar {
                secondaryStyleBar
                    .disabled(viewModel.inlineOCR != nil)
                    .fixedSize(horizontal: true, vertical: true)
            }
            primaryBar
                .fixedSize(horizontal: true, vertical: true)
            if !styleBarAbove, showsStyleBar {
                secondaryStyleBar
                    .disabled(viewModel.inlineOCR != nil)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .transaction { $0.animation = nil }
        .tint(FeaturePalette.accent)
    }

    private var primaryBar: some View {
        HStack(spacing: 6) {
            toolGroup
            Divider().frame(height: 18)
            historyGroup
                .disabled(viewModel.inlineOCR != nil)
            Divider().frame(height: 18)
            outputGroup
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: InterfaceMetrics.panelRadius)
                .fill(SettingsPalette.canvas)
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .global)
                        .onChanged { value in
                            onDragOffset?(value.translation)
                        }
                        .onEnded { _ in
                            onDragEnded?()
                        },
                    including: onDragOffset == nil ? .none : .all
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.panelRadius)
                .strokeBorder(FeaturePalette.border)
                .allowsHitTesting(false)
        )
        .shadow(color: OneBoardShadow.lg.color, radius: OneBoardShadow.lg.radius, x: 0, y: OneBoardShadow.lg.y)
    }

    private var secondaryStyleBar: some View {
        HStack(spacing: 7) {
            HStack(spacing: 5) {
                ForEach(quickColors, id: \.self) { color in
                    Button {
                        viewModel.setColor(color)
                    } label: {
                        Circle()
                            .fill(Color(nsColor: color))
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(annotationService.selectedColor.isEqual(color) ? Color.primary : Color.white.opacity(0.85), lineWidth: annotationService.selectedColor.isEqual(color) ? 2 : 1.2)
                            )
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle())
                    .help(L10n.tr("快速切换颜色"))
                }
            }

            colorPickerButton

            Divider().frame(height: 16)

            thicknessPresets

            HStack(spacing: 2) {
                Text(Self.styleLabel(for: activeStyleTool))
                    .font(.system(size: 10)).foregroundStyle(.secondary).padding(.leading, 4)
                Button(action: { viewModel.decrementStyleValue() }) {
                    AnnotationVectorIcon(kind: .minus, size: 11)
                        .frame(width: 22, height: 28)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(L10n.format("减小%@", String(describing: Self.styleLabel(for: activeStyleTool))))
                Text(styleValueText).font(.system(size: 11, weight: .medium, design: .monospaced)).frame(width: 24, height: 28)
                Button(action: { viewModel.incrementStyleValue() }) {
                    AnnotationVectorIcon(kind: .plus, size: 11)
                        .frame(width: 22, height: 28)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(L10n.format("增大%@ · Right Option", String(describing: Self.styleLabel(for: activeStyleTool))))
            }
            .padding(.horizontal, 4).frame(height: 30)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(SettingsPalette.canvas, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(FeaturePalette.border))
        .shadow(color: OneBoardShadow.md.color, radius: OneBoardShadow.md.radius, x: 0, y: OneBoardShadow.md.y)
    }

    private var activeStyleTool: AnnotationTool { viewModel.activeStyleTool }

    private var thicknessPresets: some View {
        HStack(spacing: 2) {
            presetButton(L10n.tr("细"), level: 0)
            presetButton(L10n.tr("中"), level: 1)
            presetButton(L10n.tr("粗"), level: 2)
        }
        .padding(2)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
    }

    private func presetButton(_ title: String, level: Int) -> some View {
        let isSelected = isPresetActive(level: level)
        return Button {
            applyPreset(level: level)
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? FeaturePalette.accent : .secondary)
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(isSelected ? SettingsPalette.surface : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 5))
    }

    private func isPresetActive(level: Int) -> Bool {
        switch activeStyleTool {
        case .text, .callout:
            let targets: [CGFloat] = [15, 18, 23]
            return Int(annotationService.fontSize) == Int(targets[level])
        case .number:
            let targets: [CGFloat] = [22, 28, 36]
            return Int(annotationService.numberBadgeSize) == Int(targets[level])
        case .mosaic:
            let targets: [CGFloat] = [4, 8, 14]
            return Int(annotationService.mosaicBlockSize) == Int(targets[level])
        default:
            let targets: [CGFloat] = [2, 4, 7]
            return Int(annotationService.lineWidth) == Int(targets[level])
        }
    }

    private func applyPreset(level: Int) {
        switch activeStyleTool {
        case .text, .callout:
            annotationService.fontSize = [15, 18, 23][level]
        case .number:
            annotationService.numberBadgeSize = [22, 28, 36][level]
        case .mosaic:
            annotationService.mosaicBlockSize = [4, 8, 14][level]
        default:
            annotationService.lineWidth = [2, 4, 7][level]
        }
        viewModel.applySelectedLayerStyle()
    }

    static func showsInlineStyleControls(for tool: AnnotationTool) -> Bool {
        tool != .cursor
    }

    // MARK: - 工具组

    private var toolGroup: some View {
        HStack(spacing: 3) {
            ForEach(AnnotationTool.toolbarTools, id: \.self) { tool in
                toolButton(tool)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
    }

    static func styleLabel(for tool: AnnotationTool) -> String {
        switch tool {
        case .cursor: return L10n.tr("样式")
        case .text, .callout: return L10n.tr("字号")
        case .rectangle, .ellipse, .arrow, .line: return L10n.tr("线宽")
        case .number: return L10n.tr("编号")
        case .mosaic: return L10n.tr("颗粒")
        }
    }

    private var styleValueText: String {
        switch activeStyleTool {
        case .cursor:
            return "-"
        case .rectangle, .ellipse, .arrow, .line:
            return "\(Int(annotationService.lineWidth))"
        case .text, .callout:
            return "\(Int(annotationService.fontSize))"
        case .number:
            return "\(Int(annotationService.numberBadgeSize))"
        case .mosaic:
            return "\(Int(annotationService.mosaicBlockSize))"
        }
    }

    // MARK: - 历史操作组

    private var historyGroup: some View {
        HStack(spacing: 4) {
            iconActionButton(L10n.tr("撤销 Cmd+Z"), icon: .undo) {
                viewModel.undo()
            }
            .disabled(!annotationService.canUndo)

            iconActionButton(L10n.tr("重做 Cmd+Shift+Z"), icon: .redo) {
                viewModel.redo()
            }
            .disabled(!annotationService.canRedo)

            Button {
                viewModel.cancelTextInput()
                viewModel.clearSelection()
                annotationService.clearAllWithUndo()
            } label: {
                HStack(spacing: 3) {
                    AnnotationVectorIcon(kind: .clear, size: 14)
                    if !annotationService.layers.isEmpty {
                        Text("\(annotationService.layers.count)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(FeaturePalette.accent)
                            .padding(.horizontal, 4)
                            .frame(height: 15)
                            .background(FeaturePalette.accent.opacity(0.14), in: Capsule())
                    }
                }
                .padding(.horizontal, 5)
                .frame(height: 30)
                .contentShape(RoundedRectangle(cornerRadius: OneBoardRadius.sm))
            }
            .buttonStyle(.plain)
            .contentShape(RoundedRectangle(cornerRadius: OneBoardRadius.sm))
            .modifier(ToolbarIconHoverHighlight(cornerRadius: OneBoardRadius.sm))
            .foregroundColor(Color.primary.opacity(annotationService.layers.isEmpty ? 0.35 : 0.85))
            .disabled(annotationService.layers.isEmpty)
            .help(L10n.tr("清空全部标注"))
        }
        .padding(2)
    }

    // MARK: - 输出操作组

    private var outputGroup: some View {
        HStack(spacing: 4) {
            if let onLongCapture {
                iconActionButton(L10n.tr("长截图"), icon: .longCapture) { onLongCapture() }
                    .disabled(!annotationService.layers.isEmpty || viewModel.isTextInput ||
                              viewModel.inlineOCR != nil || annotationService.currentDrawingLayer != nil)
            }
            iconActionButton(L10n.tr("保存到桌面 Cmd+S"), icon: .save) {
                viewModel.commitPendingTextInput()
                let rendered = annotationService.renderToImage(baseImage: baseImage, displaySize: displaySize)
                onSave(rendered)
            }

            iconActionButton(L10n.tr("贴图"), icon: .pin) {
                viewModel.commitPendingTextInput()
                let rendered = annotationService.renderToImage(baseImage: baseImage, displaySize: displaySize)
                onPin(rendered)
            }

            iconActionButton(L10n.tr("识别文字"), icon: .ocr, selected: viewModel.inlineOCR != nil) {
                if viewModel.inlineOCR != nil {
                    viewModel.endInlineOCR()
                    return
                }
                viewModel.commitPendingTextInput()
                let rendered = annotationService.layers.isEmpty
                    ? baseImage
                    : annotationService.renderToImage(baseImage: baseImage, displaySize: displaySize)
                handleOCROutput(rendered)
            }

            Button {
                if let text = viewModel.inlineOCR?.textForAction, !text.isEmpty {
                    viewModel.endInlineOCR()
                    onClose()
                    DispatchQueue.main.async { TranslationPanelWindowManager.shared.show(sourceText: OCRTextReflow.normalizeForTranslation(text)) }
                    return
                }
                viewModel.commitPendingTextInput()
                let rendered = annotationService.renderToImage(baseImage: baseImage, displaySize: displaySize)
                handleTranslationOutput(rendered)
            } label: {
                HStack(spacing: 4) {
                    AnnotationVectorIcon(kind: .translate, size: 14)
                    Text(L10n.tr("翻译"))
                        .font(OneBoardFont.callout)
                        .fixedSize(horizontal: true, vertical: true)
                }
                .padding(.horizontal, 6)
                .frame(height: 30)
                .contentShape(RoundedRectangle(cornerRadius: OneBoardRadius.sm))
            }
            .buttonStyle(.plain)
            .contentShape(RoundedRectangle(cornerRadius: OneBoardRadius.sm))
            .modifier(ToolbarIconHoverHighlight(cornerRadius: OneBoardRadius.sm))
            .help(L10n.tr("识别选区文字并翻译"))

            iconActionButton(L10n.tr("完成 Enter"), icon: .check, prominent: true) {
                viewModel.commitPendingTextInput()
                let rendered = annotationService.renderToImage(baseImage: baseImage, displaySize: displaySize)
                onComplete(rendered)
            }

            iconActionButton(L10n.tr("关闭 Esc"), icon: .close, muted: true) {
                onClose()
            }
        }
        .padding(2)
    }

    func handleTranslationOutput(_ image: NSImage) {
        onTranslate(image)
    }

    func handleOCROutput(_ image: NSImage) {
        onOCR(image)
    }

    // MARK: - 工具按钮

    private func toolButton(_ tool: AnnotationTool) -> some View {
        let isSelected = viewModel.inlineOCR == nil && annotationService.selectedTool == tool
        return Button(action: {
            viewModel.endInlineOCR()
            let nextTool: AnnotationTool = (isSelected && tool != .cursor) ? .cursor : tool
            viewModel.selectTool(nextTool)
            onToolSelected?(nextTool)
        }) {
            AnnotationVectorIcon(kind: tool.vectorIconKind, size: 15)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: OneBoardRadius.sm).fill(
                        isSelected
                            ? OneBoardColors.accent.opacity(0.15)
                            : Color.clear
                    )
                )
                .overlay(RoundedRectangle(cornerRadius: OneBoardRadius.sm).strokeBorder(isSelected ? OneBoardColors.accent.opacity(0.55) : .clear))
                .foregroundColor(
                    isSelected ? FeaturePalette.accent : Color.primary
                )
                .contentShape(RoundedRectangle(cornerRadius: OneBoardRadius.sm))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: OneBoardRadius.sm))
        .modifier(ToolbarIconHoverHighlight(cornerRadius: OneBoardRadius.sm, active: !isSelected))
        .help("\(tool.displayName) \(toolShortcuts[tool] ?? "")")
    }

    // MARK: - 颜色选择按钮

    private var colorPickerButton: some View {
        Button(action: { showColorPicker.toggle() }) {
            Circle()
                .fill(Color(nsColor: annotationService.selectedColor))
                .frame(width: 20, height: 20)
                .overlay(
                    Circle().stroke(Color.white, lineWidth: 1.5)
                )
                .frame(width: 28, height: 28, alignment: .center)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .help(L10n.tr("选择颜色"))
        .popover(isPresented: $showColorPicker, arrowEdge: .bottom) { colorPickerPopover }
    }

    // MARK: - 颜色选择弹窗

    private var colorPickerPopover: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 8), count: 5), spacing: 6) {
                ForEach(annotationService.presetColors, id: \.self) { color in
                    Button(action: {
                        viewModel.setColor(color)
                        showColorPicker = false
                    }) {
                        Circle()
                            .fill(Color(nsColor: color))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Circle()
                                    .stroke(annotationService.selectedColor == color ? Color.primary : Color.primary.opacity(0.15), lineWidth: annotationService.selectedColor == color ? 2 : 0.5)
                            )
                            .shadow(color: OneBoardShadow.sm.color, radius: OneBoardShadow.sm.radius, x: 0, y: OneBoardShadow.sm.y)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            Button(action: {
                showColorPicker = false
                showSystemColorPanel()
            }) {
                Label(L10n.tr("更多颜色…"), systemImage: "paintpalette")
                    .oneBoardFont(.callout)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 2)
        }
        .padding(12)
        .frame(width: 184)
    }

    private func showSystemColorPanel() {
        let panel = NSColorPanel.shared
        let coordinator = Coordinator(viewModel: viewModel)

        panel.color = annotationService.selectedColor
        panel.isContinuous = true
        panel.mode = .RGB

        objc_setAssociatedObject(panel, "colorCoordinator", coordinator, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        panel.setTarget(coordinator)
        panel.setAction(#selector(Coordinator.colorPanelDidChange(_:)))
        panel.orderFrontRegardless()
    }

    private class Coordinator: NSObject {
        weak var viewModel: AnnotationViewModel?
        init(viewModel: AnnotationViewModel) {
            self.viewModel = viewModel
        }
        @MainActor @objc func colorPanelDidChange(_ sender: NSColorPanel) {
            viewModel?.setColor(sender.color)
        }
    }

    private func iconActionButton(
        _ label: String,
        icon: AnnotationVectorKind,
        prominent: Bool = false,
        muted: Bool = false,
        selected: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let radius = prominent ? OneBoardRadius.lg : OneBoardRadius.sm
        return Button(action: action) {
            AnnotationVectorIcon(kind: icon, size: prominent ? 15 : 14)
                .frame(width: prominent ? 36 : 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(selected ? OneBoardColors.accent.opacity(0.15) : buttonBackgroundColor(prominent: prominent, muted: muted))
                )
                .foregroundColor(selected ? FeaturePalette.accent : (prominent ? SettingsPalette.onAccent : Color.primary.opacity(muted ? 0.55 : 0.85)))
                .contentShape(RoundedRectangle(cornerRadius: radius))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: radius))
        .modifier(ToolbarIconHoverHighlight(cornerRadius: radius, active: !prominent && !selected))
        .help(label)
    }

    private func buttonBackgroundColor(prominent: Bool, muted: Bool) -> Color {
        if prominent {
            return FeaturePalette.accent
        }
        return Color.clear
    }
}

private struct ToolbarIconHoverHighlight: ViewModifier {
    let cornerRadius: CGFloat
    var active: Bool = true

    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(active && isEnabled && isHovered ? Color.primary.opacity(0.07) : Color.clear)
            )
            .onHover { isHovered = $0 }
    }
}

// MARK: - OCR/翻译结果浮窗

@MainActor
final class AnnotationResultWindowManager {
    static let shared = AnnotationResultWindowManager()
    private var panel: NSPanel?
    private var previousExternalApplication: NSRunningApplication?

    private init() {}

    func close(restoreFocus: Bool = true) {
        let hadPanel = panel != nil
        let previous = previousExternalApplication
        previousExternalApplication = nil
        panel?.close()
        panel = nil
        if hadPanel {
            PluginAuxiliaryWindowFocus.postDidClose(restoreFocus: restoreFocus, previous: previous)
        }
    }

    /// 在截图窗口右侧（或左侧）显示结果
    func show(title: String, text: String, relativeTo sourceFrame: NSRect? = nil) {
        close(restoreFocus: false)
        let hostingView = NSHostingView(rootView: AnnotationResultView(title: title, text: text) { [weak self] in
            self?.close(restoreFocus: true)
        })

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 260),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = hostingView

        if let sourceFrame {
            let screenFrame = NSScreen.main?.visibleFrame ?? .zero
            let panelFrame = panel.frame
            let gap: CGFloat = 38

            var x = sourceFrame.maxX + gap
            let y = sourceFrame.midY - panelFrame.height / 2

            if x + panelFrame.width > screenFrame.maxX {
                x = sourceFrame.minX - panelFrame.width - gap
            }
            if x < screenFrame.minX {
                x = screenFrame.maxX - panelFrame.width - 8
            }

            let clampedY = min(max(y, screenFrame.minY), screenFrame.maxY - panelFrame.height)
            panel.setFrameOrigin(NSPoint(x: x, y: clampedY))
        } else {
            FloatingWindowManager.positionAtTopRight(panel, offset: 28)
        }

        previousExternalApplication = PluginAuxiliaryWindowFocus.capturePreviousExternalApplication()
        PluginAuxiliaryWindowFocus.postWillActivate()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }
}

private struct AnnotationResultView: View {
    let title: String
    let text: String
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .oneBoardFont(.headline)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(OneBoardColors.textSecondary)
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                Text(text)
                    .oneBoardFont(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(width: 320, height: 260)
        .background(SettingsPalette.canvas)
        .clipShape(RoundedRectangle(cornerRadius: OneBoardRadius.lg))
    }
}
