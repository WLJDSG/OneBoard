// OneBoard embedded settings. GPL-3.0; uses the upstream Thaw managers and cache.
import AppKit
import SwiftUI

/// The preview owns only presentation state. Simulating reveal never moves real items.
@MainActor
struct EmbeddedMenuBarSettings: View {
    let state: AppState
    @State private var expanded = true
    @State private var refreshing = false
    @State private var demonstrating = false
    @State private var demoTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                preview
                MenuBarLayoutSettingsPane(itemManager: state.itemManager, advancedSettings: state.settings.advanced)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .environment(state)
        .environment(\.embeddedOneBoardSettings, true)
        .toggleStyle(EmbeddedSettingsToggleStyle())
        .controlSize(.small)
        .tint(EmbeddedSettingsStyle.accent)
        .frame(minWidth: 480, minHeight: 350)
        .task {
            state.imageCache.markSettingsPaneOpened()
            await refresh()
        }
        .onDisappear {
            stopDemo()
            CustomTooltipPanel.shared.dismiss()
            state.imageCache.markSettingsPaneClosed()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            Task { await refresh() }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    previewTitle
                    Spacer(minLength: 12)
                    previewActions
                }
                VStack(alignment: .leading, spacing: 12) {
                    previewTitle
                    previewActions
                }
            }
            menuStrip
            HStack(alignment: .bottom, spacing: 16) {
                Text(previewCaption)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                // Reserve the shelf's space so switching preview state never moves the editor.
                previewShelf
                    .opacity(expanded ? 1 : 0)
                    .offset(y: reduceMotion || expanded ? 0 : -8)
                    .scaleEffect(reduceMotion || expanded ? 1 : 0.98, anchor: .topTrailing)
                    .accessibilityHidden(!expanded)
                    .allowsHitTesting(false)
                    .animation(reduceMotion ? nil : (expanded ? .easeOut(duration: 0.2) : .easeIn(duration: 0.15)), value: expanded)
            }
            .padding(.trailing, 2)
        }
        .padding(18)
        .background(EmbeddedSettingsStyle.previewBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.06)))
    }

    private var previewTitle: some View {
        Text("实时预览").font(.system(size: 16, weight: .semibold))
    }

    private var previewActions: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                previewChoice("收起", value: false)
                previewChoice("展开", value: true)
            }
            .padding(2)
            .background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.05)))
            Button(action: demonstrate) {
                Label(demonstrating ? "演示中" : "演示展开", systemImage: "play.fill")
                    .frame(minWidth: 78)
            }
            .buttonStyle(EmbeddedPreviewButtonStyle())
        }
    }

    private func previewChoice(_ title: String, value: Bool) -> some View {
        Button {
            stopDemo()
            expanded = value
        } label: {
            Text(title).frame(width: 48)
        }
        .buttonStyle(EmbeddedPreviewButtonStyle(selected: expanded == value, segmented: true))
        .accessibilityAddTraits(expanded == value ? .isSelected : [])
    }

    private var menuStrip: some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                finderMenu
                HStack(spacing: 12) {
                    Image(systemName: "apple.logo")
                    Text("Finder").fontWeight(.semibold)
                    Text("文件")
                    Text("编辑")
                }.fixedSize()
                HStack(spacing: 12) {
                    Image(systemName: "apple.logo")
                    Text("Finder").fontWeight(.semibold)
                }.fixedSize()
                Image(systemName: "apple.logo").fixedSize()
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            Rectangle().fill(.primary.opacity(0.16)).frame(width: 1, height: 14)
            HStack(spacing: 10) { visiblePreviewIcons }
                .fixedSize()
                .layoutPriority(1)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 36)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private var finderMenu: some View {
        HStack(spacing: 12) {
            Image(systemName: "apple.logo")
            Text("Finder").fontWeight(.semibold)
            ForEach(["文件", "编辑", "显示", "前往", "窗口", "帮助"], id: \.self) { Text($0) }
        }.fixedSize()
    }

    private var visiblePreviewIcons: some View {
        ForEach(visibleItems, id: \.tag) { item in
            if item.tag == .visibleControlItem {
                Button {
                    stopDemo()
                    expanded.toggle()
                } label: {
                    previewIcon(item)
                }
                .buttonStyle(EmbeddedPreviewButtonStyle(segmented: true))
                .accessibilityLabel(expanded ? "收起预览" : "展开预览")
            } else {
                previewIcon(item)
            }
        }
    }

    private var visibleItems: [MenuBarItem] {
        state.itemManager.itemCache.managedItems(for: .visible)
    }

    private var hiddenItems: [MenuBarItem] {
        state.itemManager.itemCache.managedItems(for: .hidden).filter { !$0.isControlItem }
    }

    private var previewCaption: String {
        refreshing && hiddenItems.isEmpty ? "正在读取图标…" : "仅演示展开效果"
    }

    private var previewShelf: some View {
        Group {
            if hiddenItems.isEmpty {
                Text("暂无收起的图标").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                MenuBarFlowLayout(maxWidth: 260, spacing: 12, rowSpacing: 10) {
                    ForEach(hiddenItems, id: \.tag) { previewIcon($0) }
                }
            }
        }
        .padding(12)
        .background(EmbeddedSettingsStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.07)))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
    }

    private func previewIcon(_ item: MenuBarItem) -> some View {
        let capture = state.imageCache.image(for: item.tag)?.presentationImage(for: item.tag)
        let image = capture ?? item.sourceApplication?.icon
        let size = image.map { MenuBarGlyphAppearance.presentationSize(for: $0.size) } ?? CGSize(width: 22, height: 22)
        return Group {
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: "app.dashed").resizable().scaledToFit() }
        }
        .frame(width: size.width, height: size.height)
        .frame(minWidth: 24, minHeight: 24)
        .accessibilityLabel(item.displayName)
    }

    private func stopDemo() {
        demoTask?.cancel()
        demoTask = nil
        demonstrating = false
    }

    private func demonstrate() {
        stopDemo()
        demonstrating = true
        expanded = false
        demoTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            expanded = true
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            expanded = false
            demonstrating = false
        }
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await state.itemManager.cacheItemsRegardless(skipRecentMoveCheck: true)
        guard !Task.isCancelled else { return }
        await state.imageCache.updateCacheWithoutChecks(sections: MenuBarSection.Name.allCases)
    }
}

/// Native focus is retained; only small hover/press feedback is animated.
private struct EmbeddedPreviewButtonStyle: ButtonStyle {
    var selected = false
    var segmented = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, segmented ? 4 : 12)
            .frame(height: 30)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? EmbeddedSettingsStyle.accent : (hovered ? Color.primary.opacity(0.05) : (segmented ? .clear : EmbeddedSettingsStyle.surface)), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(segmented ? 0 : 0.08)))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
    }
}
