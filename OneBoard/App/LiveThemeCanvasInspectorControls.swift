import AppKit
import OneBoardCore
import OneBoardDesignSystem
import SwiftUI

/// 实时画布 4 级编辑作用域：L1 全局令牌 / L2 同类组件 / L3 仅当前页 / L4 仅此元素。
enum LiveCanvasEditScope: String, CaseIterable, Identifiable {
    case global = "全局令牌"
    case role = "同类组件"
    case page = "仅当前页"
    case element = "仅此元素"
    var id: String { rawValue }

    var badgeColor: Color {
        switch self {
        case .global: return Color(red: 0.05, green: 0.60, blue: 1.0)
        case .role: return .teal
        case .page: return .orange
        case .element: return .indigo
        }
    }

    var shortLabel: String {
        switch self {
        case .global: return L10n.tr("全局")
        case .role: return L10n.tr("同类")
        case .page: return L10n.tr("本页")
        case .element: return L10n.tr("单项")
        }
    }
}

/// 实时画布草稿撤销/重做历史栈（上限 60 步，支持连续拖拽/滑块防抖合并）。
@MainActor
final class LiveCanvasHistoryStack: ObservableObject {
    @Published private(set) var undoCount = 0
    @Published private(set) var redoCount = 0

    private var undoStack: [OneBoardThemeDefinition] = []
    private var redoStack: [OneBoardThemeDefinition] = []
    private var lastPushDate: Date = .distantPast
    private let maxEntries = 60

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func reset() {
        undoStack.removeAll()
        redoStack.removeAll()
        lastPushDate = .distantPast
        syncCounts()
    }

    func recordChange(from previous: OneBoardThemeDefinition, to current: OneBoardThemeDefinition, coalescingWindow: TimeInterval = 0.45) {
        guard previous != current else { return }
        let now = Date()
        if now.timeIntervalSince(lastPushDate) >= coalescingWindow || undoStack.isEmpty {
            undoStack.append(previous)
            if undoStack.count > maxEntries {
                undoStack.removeFirst(undoStack.count - maxEntries)
            }
        }
        lastPushDate = now
        redoStack.removeAll()
        syncCounts()
    }

    func undo(current: OneBoardThemeDefinition) -> OneBoardThemeDefinition? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        lastPushDate = .distantPast
        syncCounts()
        return previous
    }

    func redo(current: OneBoardThemeDefinition) -> OneBoardThemeDefinition? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        lastPushDate = .distantPast
        syncCounts()
        return next
    }

    private func syncCounts() {
        undoCount = undoStack.count
        redoCount = redoStack.count
    }
}

/// 安全切换系统光标的辅助修饰器（避免 SwiftUI 悬停栈不匹配）。
struct CursorHoverModifier: ViewModifier {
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

/// 带 −/+ 单步微调、可直接键入精确数值（px / % / °）与单项重置的检查器滑块行。
struct PrecisionSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let defaultValue: Double
    let format: (Double) -> String
    var displayScale: Double = 1.0

    @State private var isEditingText = false
    @State private var draftText = ""
    @FocusState private var textFocused: Bool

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
                if isEditingText {
                    TextField("", text: $draftText)
                        .font(.system(size: 11, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 54)
                        .focused($textFocused)
                        .onSubmit(commitText)
                        .onChange(of: textFocused) { _, focused in
                            if !focused { commitText() }
                        }
                } else {
                    Button {
                        let shown = value * displayScale
                        draftText = abs(shown.rounded() - shown) < 0.05
                            ? String(Int(shown.rounded()))
                            : String(format: "%.2f", shown)
                        isEditingText = true
                        DispatchQueue.main.async {
                            textFocused = true
                        }
                    } label: {
                        Text(format(value))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(SettingsPalette.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("点击直接输入数值"))
                }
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

    private func commitText() {
        let cleaned = draftText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "px", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: "°", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Double(cleaned), displayScale > 0 {
            let scaled = parsed / displayScale
            value = min(range.upperBound, max(range.lowerBound, scaled))
        }
        isEditingText = false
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

/// 带可直接编辑/粘贴 Hex 输入框的精密颜色行。
struct PrecisionColorRow: View {
    let label: String
    @Binding var hex: String
    var supportsOpacity: Bool = false

    @State private var textValue: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11.5))
            Spacer(minLength: 4)
            TextField("#RRGGBB", text: $textValue)
                .font(.system(size: 10.5, design: .monospaced))
                .textFieldStyle(.plain)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .frame(width: supportsOpacity ? 76 : 64)
                .background(SettingsPalette.hover.opacity(0.7), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(isFocused ? SettingsPalette.accent.opacity(0.7) : SettingsPalette.border.opacity(0.6), lineWidth: 1)
                )
                .focused($isFocused)
                .onSubmit(commitHex)
                .onChange(of: isFocused) { _, focused in
                    if !focused { commitHex() }
                }
                .onAppear { textValue = hex }
                .onChange(of: hex) { _, newValue in
                    if !isFocused { textValue = newValue }
                }

            ColorPicker(
                "",
                selection: Binding(
                    get: { Color(nsColor: OneBoardThemeColorParser.nsColor(fromHex: hex, fallback: .gray)) },
                    set: { hex = OneBoardThemeColorParser.hexString(from: NSColor($0), includeAlpha: supportsOpacity) }
                ),
                supportsOpacity: supportsOpacity
            )
            .labelsHidden()
        }
    }

    private func commitHex() {
        let cleaned = textValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if cleaned.count == 3 && cleaned.allSatisfy({ $0.isHexDigit }) {
            let expanded = cleaned.map { "\($0)\($0)" }.joined().uppercased()
            hex = "#" + expanded
        } else if (cleaned.count == 6 || cleaned.count == 8) && cleaned.allSatisfy({ $0.isHexDigit }) {
            hex = "#" + cleaned.uppercased()
        } else {
            textValue = hex
        }
    }
}

/// 可选颜色精密行（支持「跟随默认」清空覆写）。
struct OptionalPrecisionColorRow: View {
    let label: String
    @Binding var hex: String?
    let fallbackHex: String
    var supportsOpacity: Bool = true

    var body: some View {
        HStack(spacing: 5) {
            PrecisionColorRow(
                label: label,
                hex: Binding(
                    get: { hex ?? fallbackHex },
                    set: { hex = $0 }
                ),
                supportsOpacity: supportsOpacity
            )
            if hex != nil {
                Button {
                    hex = nil
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("跟随默认"))
            }
        }
    }
}

/// 可搜索并实时预览 macOS 已安装字体家族的选择浮层。
struct FontFamilyPickerPopover: View {
    @Binding var selectedFamily: String?
    let onDismiss: () -> Void

    @State private var query = ""
    private static let allFamilies: [String] = NSFontManager.shared.availableFontFamilies.sorted()

    private var filtered: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Self.allFamilies }
        return Self.allFamilies.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(L10n.tr("选择本机字体"))
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if selectedFamily != nil {
                    Button(L10n.tr("跟随系统")) {
                        selectedFamily = nil
                        onDismiss()
                    }
                    .controlSize(.small)
                }
            }

            TextField(L10n.tr("搜索字体名称…"), text: $query)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filtered, id: \.self) { family in
                        let isSelected = selectedFamily == family
                        Button {
                            selectedFamily = family
                            onDismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Text(family)
                                    .font(.custom(family, size: 12.5))
                                    .lineLimit(1)
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(SettingsPalette.accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? SettingsPalette.accent.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 240)
        }
        .padding(12)
        .frame(width: 260)
    }
}

/// 可折叠检查器分组卡片（支持外部自动展开与高亮定位）。
struct InspectorCollapsibleSection<Content: View>: View {
    let title: String
    var sectionID: String? = nil
    var activeFocusID: String? = nil
    @State private var isExpanded: Bool
    @ViewBuilder let content: Content

    private var isHighlighted: Bool {
        guard let sectionID, let activeFocusID else { return false }
        return sectionID == activeFocusID
    }

    init(
        _ title: String,
        sectionID: String? = nil,
        activeFocusID: String? = nil,
        defaultExpanded: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.sectionID = sectionID
        self.activeFocusID = activeFocusID
        self._isExpanded = State(initialValue: defaultExpanded || (sectionID != nil && sectionID == activeFocusID))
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
                        .foregroundStyle(isHighlighted ? SettingsPalette.accent : .secondary)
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
                .strokeBorder(
                    isHighlighted ? SettingsPalette.accent.opacity(0.75) : SettingsPalette.border.opacity(0.65),
                    lineWidth: isHighlighted ? 1.3 : 1
                )
        )
        .onChange(of: activeFocusID) { _, newID in
            if let sectionID, sectionID == newID && !isExpanded {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded = true
                }
            }
        }
    }
}
