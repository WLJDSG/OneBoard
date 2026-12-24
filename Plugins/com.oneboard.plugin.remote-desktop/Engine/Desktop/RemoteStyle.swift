import AppKit
import SwiftUI

/// The signed helper is a separate process and cannot use the host plugin bridge.
enum RemotePalette {
    private static func color(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    static let accent = color(NSColor(srgbRed: 0.22, green: 0.36, blue: 0.88, alpha: 1),
                              NSColor(srgbRed: 0.43, green: 0.76, blue: 0.69, alpha: 1))
    static let canvas = color(NSColor(white: 0.96, alpha: 1), NSColor(white: 0.14, alpha: 1))
    static let card = color(.white, NSColor(white: 0.18, alpha: 1))
    static let stroke = color(.black.withAlphaComponent(0.085), .white.withAlphaComponent(0.09))
    static let secondaryFill = color(.black.withAlphaComponent(0.055), .white.withAlphaComponent(0.09))
    static let secondaryHover = color(.black.withAlphaComponent(0.09), .white.withAlphaComponent(0.14))
    static let onAccent = color(.white, NSColor(white: 0.10, alpha: 1))
    static let sidebarSurface = color(NSColor(white: 0.985, alpha: 0.92), NSColor(white: 0.17, alpha: 0.92))
    static let sidebarSelected = color(NSColor(srgbRed: 0.22, green: 0.36, blue: 0.88, alpha: 0.12),
                                       NSColor(srgbRed: 0.43, green: 0.76, blue: 0.69, alpha: 0.18))
}

struct RemoteCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RemotePalette.card, in: .rect(cornerRadius: 12))
            .clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(RemotePalette.stroke).allowsHitTesting(false))
    }
}

struct RemoteSectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .padding(.top, 2)
    }
}

struct RemoteToggleRow: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var disabled = false

    init(_ symbol: String, _ title: String, subtitle: String? = nil, isOn: Binding<Bool>, disabled: Bool = false) {
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self._isOn = isOn
        self.disabled = disabled
    }

    var body: some View {
        HStack(spacing: 13) {
            RemoteIcon(symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(disabled)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, subtitle == nil ? 0 : 10)
        .frame(minHeight: subtitle == nil ? 48 : 54)
    }
}

/// Keep primary actions visible when the system picker or another app owns focus.
struct RemotePrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 15).frame(minWidth: 70, minHeight: 30)
            .foregroundStyle(RemotePalette.onAccent)
            .background(RemotePalette.accent, in: .rect(cornerRadius: 8))
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.42)
            .contentShape(Rectangle())
    }
}

struct RemoteSecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).frame(minHeight: 30)
            .foregroundStyle(Color.primary)
            .background(hovered ? RemotePalette.secondaryHover : RemotePalette.secondaryFill,
                        in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(RemotePalette.stroke).allowsHitTesting(false))
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

struct RemoteIcon: View {
    let symbol: String
    init(_ symbol: String) { self.symbol = symbol }

    var body: some View {
        Image(systemName: symbol).font(.system(size: 16, weight: .medium))
            .foregroundStyle(RemotePalette.accent).frame(width: 28, height: 28)
            .background(RemotePalette.accent.opacity(0.09), in: .rect(cornerRadius: 8))
            .frame(width: 34).accessibilityHidden(true)
    }
}

struct RemoteChevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

struct RemoteRow: View {
    let symbol: String
    let title: String
    var value: String = ""
    var action: (() -> Void)?
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ symbol: String, _ title: String, value: String = "", action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.value = value
        self.action = action
    }
    var body: some View {
        if let action {
            Button(action: action) { label }
                .buttonStyle(.plain)
                .onHover { inside in
                    if reduceMotion { hovered = inside }
                    else { withAnimation(.easeOut(duration: 0.15)) { hovered = inside } }
                }
        } else { label }
    }

    private var label: some View {
        HStack(spacing: 13) {
            RemoteIcon(symbol)
            Text(title).font(.system(size: 14))
            Spacer(minLength: 4)
            if !value.isEmpty {
                Text(value).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            if action != nil { RemoteChevron() }
        }
        .frame(minHeight: 48)
        .padding(.horizontal, 18)
        .background(action != nil && hovered ? RemotePalette.secondaryFill.opacity(0.65) : .clear)
        .contentShape(Rectangle())
    }
}

struct RemoteSidebarItem: View {
    let symbol: String
    let title: String
    let selected: Bool
    var badgeText: String? = nil
    var dotColor: Color? = nil
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? RemotePalette.accent : Color.secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 13.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                if let badgeText, !badgeText.isEmpty {
                    Text(badgeText)
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? RemotePalette.sidebarSelected : (hovered ? RemotePalette.secondaryFill.opacity(0.75) : .clear),
                in: .rect(cornerRadius: 8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if reduceMotion { hovered = inside }
            else { withAnimation(.easeOut(duration: 0.15)) { hovered = inside } }
        }
    }
}

struct RemotePageHeader<Trailing: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: () -> Trailing

    init(symbol: String, title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RemoteIcon(symbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 19, weight: .semibold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }
}

extension RemotePageHeader where Trailing == EmptyView {
    init(symbol: String, title: String, subtitle: String? = nil) {
        self.init(symbol: symbol, title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct RemoteSheetChrome<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var closeTitle: String = "完成"
    var width: CGFloat = 540
    var showClose: Bool = true
    var onClose: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 12)
                if showClose, let onClose {
                    Button(closeTitle, action: onClose)
                        .buttonStyle(RemoteSecondaryButton())
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            Divider()
            ScrollView {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .hideAppKitScrollIndicators()
        }
        .frame(width: width)
        .background(RemotePalette.canvas)
    }
}

extension View {
    func hideAppKitScrollIndicators() -> some View { scrollIndicators(.never) }
}
