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
}

struct RemoteCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RemotePalette.card, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(RemotePalette.stroke).allowsHitTesting(false))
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

    init(_ symbol: String, _ title: String, value: String = "", action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.title = title
        self.value = value
        self.action = action
    }
    var body: some View {
        if let action {
            Button(action: action) { label }.buttonStyle(.plain)
        } else { label }
    }

    private var label: some View {
        HStack(spacing: 13) {
            RemoteIcon(symbol)
            Text(title)
            Spacer(minLength: 4)
            if !value.isEmpty {
                Text(value).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            if action != nil { RemoteChevron() }
        }.frame(minHeight: 49).padding(.horizontal, 18).contentShape(Rectangle())
    }
}

struct RemoteArrow: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 32, height: 32)
                .background(.primary.opacity(hovered ? 0.08 : 0), in: .rect(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
            .onHover { hovered = $0 }
    }
}

extension View {
    func hideAppKitScrollIndicators() -> some View { scrollIndicators(.never) }
}
