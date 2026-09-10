//
//  LayoutBar.swift
//  Project: Thaw
//
//  Copyright (Ice) © 2023–2025 Jordan Baird
//  Copyright (Thaw) © 2026 Toni Förster
//  Licensed under the GNU GPLv3

import SwiftUI

struct LayoutBar: View {
    private struct Representable: NSViewRepresentable {
        let appState: AppState
        let section: MenuBarSection.Name

        func makeNSView(context _: Context) -> LayoutBarScrollView {
            LayoutBarScrollView(appState: appState, section: section)
        }

        func updateNSView(_: LayoutBarScrollView, context _: Context) {
            // Intentionally empty: `LayoutBarScrollView` wires itself to shared
            // state during initialization, so subsequent updates arrive through
            // its internal observers rather than SwiftUI's representable hook.
        }
    }

    private struct WrappingRepresentable: NSViewRepresentable {
        let appState: AppState
        let section: MenuBarSection.Name
        func makeNSView(context: Context) -> LayoutBarPaddingView {
            LayoutBarPaddingView(appState: appState, section: section, wrapsItems: true)
        }
        func updateNSView(_ view: LayoutBarPaddingView, context: Context) {
            view.invalidateIntrinsicContentSize()
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: LayoutBarPaddingView, context: Context) -> CGSize? {
            nsView.wrappedSize(for: proposal.width ?? 400)
        }
    }

    @Environment(\.embeddedOneBoardSettings) private var embedded
    @Environment(AppState.self) var appState: AppState
    let imageCache: MenuBarItemImageCache

    let section: MenuBarSection.Name

    private var backgroundShape: some InsettableShape {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    var body: some View {
        mainContent
            .frame(minHeight: embedded ? 56 : 48, maxHeight: embedded ? nil : 48)
            .frame(maxWidth: .infinity)
            .menuBarItemContainer(appState: appState)
            .containerShape(backgroundShape)
            .clipShape(backgroundShape)
            .contentShape([.interaction, .focusEffect], backgroundShape)
            .overlay {
                backgroundShape
                    .strokeBorder(.quaternary)
            }
    }

    @ViewBuilder
    private var mainContent: some View {
        // Item views already retain captures and resolve application-icon fallbacks.
        // A missing capture must not remove the entire editor while items are hidden.
        if embedded {
            // Register cache dependencies so image/row size changes remeasure the native view.
            let _ = imageCache.images
            let _ = appState.itemManager.itemCache
            WrappingRepresentable(appState: appState, section: section)
                .overlay(alignment: .leading) {
                    if appState.itemManager.itemCache.managedItems(for: section).isEmpty {
                        Text("拖动图标到这里")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .padding(.horizontal, 16).allowsHitTesting(false)
                    }
                }
        } else {
            Representable(appState: appState, section: section)
        }
    }
}
