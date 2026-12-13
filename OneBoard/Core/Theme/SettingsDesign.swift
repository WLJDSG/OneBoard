import AppKit
import OneBoardCore
import SwiftUI

/// 设置与工具外壳共用视觉令牌，不参与截图原图或标注颜色。
public enum SettingsPalette {
    public static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.43, green: 0.76, blue: 0.69, alpha: 1)
            : NSColor(red: 0.22, green: 0.36, blue: 0.88, alpha: 1)
    })
    public static let teal = Color(nsColor: .systemTeal)
    public static let ink = Color.primary
    public static let muted = Color.secondary
    public static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.96, alpha: 1)
    })
    public static let surface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.18, alpha: 1) : .white
    })
    public static let border = Color.primary.opacity(0.09)
    public static let hover = Color.primary.opacity(0.055)
    public static let onAccent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : .white
    })
}

public enum InterfaceMetrics {
    public static let panelRadius: CGFloat = 16
    public static let cardRadius: CGFloat = 12
    public static let controlRadius: CGFloat = 8
    public static let controlHeight: CGFloat = 30
    public static let panelInset: CGFloat = 16
    public static let pageInset: CGFloat = 28
}

public struct SettingsBackdrop: View {
    public init() {}
    public var body: some View {
        SettingsPalette.canvas.ignoresSafeArea()
    }
}

public struct SettingsCard<Content: View>: View {
    @ViewBuilder public var content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .featureCardStyle()
    }
}

/// 使用 Section 的公开子视图 API 保留现有控件及绑定，只调整排版。
public struct SettingsForm<Content: View>: View {
    public var inset: CGFloat = InterfaceMetrics.pageInset
    @ViewBuilder public var content: Content
    public init(inset: CGFloat = InterfaceMetrics.pageInset, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(sections: content) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        if !section.header.isEmpty {
                            VStack(alignment: .leading, spacing: 6) { ForEach(section.header) { $0 } }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                        }
                        SettingsCard {
                            VStack(spacing: 0) {
                                ForEach(section.content) { row in
                                    if row.id != section.content.first?.id {
                                        Divider().opacity(0.45).padding(.horizontal, 20)
                                    }
                                    row
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 20)
                                        .padding(.vertical, 14)
                                }
                            }
                        }
                        if !section.footer.isEmpty {
                            VStack(alignment: .leading, spacing: 4) { ForEach(section.footer) { $0 } }
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineSpacing(3)
                                .padding(.horizontal, 4)
                        }
                    }
                }
            }
            .padding(.horizontal, inset)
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
}

public struct SettingsBadgeIcon: View {
    public let symbol: String
    public let color: Color
    public var size: CGFloat = 22

    public init(symbol: String, color: Color, size: CGFloat = 22) {
        self.symbol = symbol
        self.color = color
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(color)
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct SettingsActionStyle: ButtonStyle {
    public var prominent = false
    @Environment(\.isEnabled) private var enabled
    public init(prominent: Bool = false) { self.prominent = prominent }
    public func makeBody(configuration: Configuration) -> some View {
        Action(configuration: configuration, prominent: prominent, enabled: enabled)
    }

    private struct Action: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        let enabled: Bool
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .frame(minHeight: InterfaceMetrics.controlHeight)
                .foregroundStyle(prominent ? SettingsPalette.onAccent : SettingsPalette.ink)
                .background(prominent ? SettingsPalette.accent : SettingsPalette.hover,
                            in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius)
                    .strokeBorder(hovered && enabled ? SettingsPalette.accent.opacity(0.45) : .clear))
                .contentShape(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius))
                .scaleEffect(enabled && configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.4)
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
    public let selected: Bool
    public var namespace: Namespace.ID? = nil
    public let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(title: String, icon: String, iconColor: Color? = nil, selected: Bool, namespace: Namespace.ID? = nil, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.iconColor = iconColor
        self.selected = selected
        self.namespace = namespace
        self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let iconColor {
                    SettingsBadgeIcon(symbol: icon, color: iconColor, size: 22)
                        .scaleEffect(hovered && !reduceMotion ? 1.06 : 1)
                } else {
                    Image(systemName: icon)
                        .accessibilityHidden(true)
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 22)
                }
                Text(L10n.tr(title)).font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .help(L10n.tr(title))
                Spacer(minLength: 0)
                // 选中标记始终占位，避免点击后压缩标题并改变行高。
                Circle().fill(SettingsPalette.accent).frame(width: 5, height: 5)
                    .scaleEffect(selected ? 1 : 0.4)
                    .opacity(selected ? 1 : 0).accessibilityHidden(true)
            }
            .foregroundStyle(selected ? SettingsPalette.accent : (hovered ? .primary : .secondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if selected {
                    if let namespace {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(SettingsPalette.accent.opacity(0.11))
                            .matchedGeometryEffect(id: "settings.sidebar.selection", in: namespace)
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(SettingsPalette.accent.opacity(0.11))
                    }
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(hovered ? 0.045 : 0))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : InterfaceMotion.feedback, value: hovered)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        HStack {
            configuration.label.accessibilityHidden(true)
            Spacer()
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden().toggleStyle(.switch)
        }
    }
}

public struct SettingsFieldStyle: LabeledContentStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 24) {
            configuration.label.font(.system(size: 13, weight: .medium))
            Spacer(minLength: 20)
            configuration.content.foregroundStyle(.secondary)
        }
    }
}

/// 设置页和工具箱共用品牌区，避免分别维护两种窗口语言。
public struct WorkspaceSidebarBrand: View {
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
        HStack(spacing: 10) {
            if let icon = Self.appIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 21)).foregroundStyle(SettingsPalette.onAccent)
                    .frame(width: 42, height: 42)
                    .background(SettingsPalette.accent, in: RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("OneBoard").font(.system(size: 18, weight: .bold))
            }
        }.padding(.horizontal, 12).padding(.bottom, 22)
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
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        Button(action: showMenu) {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(.system(size: compact ? 11.5 : 12, weight: .medium))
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
                hovered && enabled ? SettingsPalette.hover : SettingsPalette.surface,
                in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous)
                    .strokeBorder(hovered && enabled ? SettingsPalette.accent.opacity(0.45) : SettingsPalette.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius, style: .continuous))
        }
        .buttonStyle(.plain)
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
        HStack(spacing: 3) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: compact ? 11.5 : 12, weight: selection == option.value ? .semibold : .medium))
                        .lineLimit(1)
                }
                .buttonStyle(FeatureSelectionStyle(selected: selection == option.value, horizontalPadding: compact ? 8 : 11))
            }
        }
        .padding(3)
        .background(
            SettingsPalette.hover.opacity(0.65),
            in: RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius + 3, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.controlRadius + 3, style: .continuous)
                .strokeBorder(SettingsPalette.border, lineWidth: 1)
        )
        .fixedSize(horizontal: true, vertical: true)
    }
}
