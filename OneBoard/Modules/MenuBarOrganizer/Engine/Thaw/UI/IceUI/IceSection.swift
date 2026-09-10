//
//  IceSection.swift
//  Project: Thaw
//
//  Copyright (Ice) © 2023–2025 Jordan Baird
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import SwiftUI

struct IceSection<Header: View, Content: View, Footer: View>: View {
    @Environment(\.embeddedOneBoardSettings) private var embedded
    private let header: Header
    private let content: Content
    private let footer: Footer
    private let isBordered: Bool

    init(
        isBordered: Bool = true,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.isBordered = isBordered
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    init(
        isBordered: Bool = true,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) where Header == EmptyView {
        self.init(isBordered: isBordered) {
            EmptyView()
        } content: {
            content()
        } footer: {
            footer()
        }
    }

    init(
        isBordered: Bool = true,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content
    ) where Footer == EmptyView {
        self.init(isBordered: isBordered) {
            header()
        } content: {
            content()
        } footer: {
            EmptyView()
        }
    }

    init(
        isBordered: Bool = true,
        @ViewBuilder content: () -> Content
    ) where Header == EmptyView, Footer == EmptyView {
        self.init(isBordered: isBordered) {
            EmptyView()
        } content: {
            content()
        } footer: {
            EmptyView()
        }
    }

    init(
        _ title: LocalizedStringKey,
        isBordered: Bool = true,
        @ViewBuilder content: () -> Content
    ) where Header == Text, Footer == EmptyView {
        self.init(isBordered: isBordered) {
            // No explicit font — the native grouped Section header styles it.
            Text(title)
        } content: {
            content()
        }
    }

    var body: some View {
        // Native grouped Section. The OS provides the glass card, row insets,
        // and separators between rows. `isBordered == false` opts out of the
        // card via a cleared row background.
        //
        // - Important: Because this wraps a native `Section`, an `IceSection`
        //   must be a direct child of a `List`/`Form` (e.g. the `Form` inside
        //   ``IceForm``). Wrapping it in an intermediate container such as a
        //   `VStack` collapses it into a single plain row, losing the grouped
        //   card, insets, and separators.
        if embedded {
            VStack(alignment: .leading, spacing: 10) {
                headerView
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                VStack(spacing: 0) {
                    Group(subviews: content) { rows in
                        ForEach(rows) { row in
                            if row.id != rows.first?.id { Divider().opacity(0.45).padding(.horizontal, 20) }
                            row
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 14)
                        }
                    }
                }
                .background(isBordered ? EmbeddedSettingsStyle.surface : .clear, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(isBordered ? 0.09 : 0)))
                footerView.font(.system(size: 11)).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        } else if isBordered {
            nativeSection
        } else {
            nativeSection
                .listRowBackground(Color.clear)
        }
    }

    private var nativeSection: some View {
        Section {
            content
        } header: {
            headerView
        } footer: {
            footerView
        }
    }

    @ViewBuilder
    private var headerView: some View {
        if Header.self != EmptyView.self {
            header
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private var footerView: some View {
        if Footer.self != EmptyView.self {
            footer
        }
    }
}
