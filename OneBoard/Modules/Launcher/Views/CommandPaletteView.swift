import AppKit
import SwiftUI

/// 全局居中命令面板（macOS 毛玻璃质感、单列结果列表）。
struct CommandPaletteView: View {
    @ObservedObject var viewModel: CommandPaletteViewModel
    @FocusState private var isSearchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            Divider().opacity(0.32)
            resultsList
            Divider().opacity(0.32)
            footerBar
        }
        .frame(width: 640)
        .background(
            ZStack {
                CommandPaletteVisualEffectBackdrop()
                (colorScheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.28))
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.24 : 0.65),
                            FeaturePalette.border
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
        .onChange(of: viewModel.focusRequestID) { _, _ in
            // 窗口被 orderOut 再显示时，SwiftUI 的 @FocusState 不会重新下发响应者，
            // 必须先置 false 再置 true 才会真正调用 makeFirstResponder。
            isSearchFocused = false
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(FeaturePalette.accent)

            TextField(
                L10n.tr("搜索应用、标签页（tab ）、文件（f ）、工具…"),
                text: $viewModel.query
            )
            .textFieldStyle(.plain)
            .font(.system(size: 15))
            .focused($isSearchFocused)
            .onSubmit {
                viewModel.executeSelected()
            }

            if !viewModel.query.isEmpty {
                Button {
                    viewModel.query = ""
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(L10n.tr("清空"))
                .accessibilityLabel(L10n.tr("清空"))
            }

            if LauncherCoordinator.shared.isLaunchpadEnabled {
                Button {
                    viewModel.onSwitchToLaunchpad?()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.grid.3x3.fill")
                            .font(.system(size: 11, weight: .medium))
                        Text(L10n.tr("启动台"))
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(Capsule(style: .continuous).fill(.primary.opacity(0.08)))
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(.white.opacity(colorScheme == .dark ? 0.14 : 0.45), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
                .help(L10n.tr("切换到全屏启动台"))
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                if viewModel.results.isEmpty && viewModel.isPureTabMode {
                    VStack(spacing: 8) {
                        Image(systemName: "safari")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(L10n.tr("未检测到运行中的浏览器标签页"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
                } else if viewModel.results.isEmpty && viewModel.isPureFileMode {
                    VStack(spacing: 8) {
                        Image(systemName: viewModel.isSearchingFiles ? "magnifyingglass" : "doc.text.magnifyingglass")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(viewModel.isSearchingFiles
                             ? L10n.tr("正在搜索本机文件…")
                             : L10n.tr("输入关键词搜索本机文件，例如 f pdf 合同"))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 280)
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(viewModel.results.enumerated()), id: \.element.id) { index, item in
                            CommandPaletteRow(
                                item: item,
                                isSelected: index == viewModel.selectedIndex,
                                colorScheme: colorScheme
                            )
                            .id(item.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                viewModel.selectedIndex = index
                                viewModel.execute(item: item)
                            }
                        }
                    }
                    .padding(8)
                }
            }
            .scrollIndicators(.hidden)
            .hideAppKitScrollIndicators()
            .frame(height: 332)
            .onChange(of: viewModel.selectedIndex) { _, newIndex in
                guard viewModel.results.indices.contains(newIndex) else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(viewModel.results[newIndex].id, anchor: .center)
                }
            }
        }
    }

    private var footerBar: some View {
        let selected = viewModel.selectedItem
        let isFile = selected?.kind == .file
        let isMemory = selected?.kind == .screenMemory
        let isBrowserTab = selected?.kind == .browserTab
        let isRecallAsk = selected?.id == "screenMemory.askInline" || selected?.id == "screenMemory.showAll"
        let hasFileURL = selected?.fileURL != nil && !isMemory
        let canPreview = viewModel.selectedPreviewURL != nil
        let enterLabel: String = {
            if isBrowserTab { return L10n.tr("切换标签页") }
            if isFile { return L10n.tr("打开") }
            if isRecallAsk { return L10n.tr("直接提问") }
            if isMemory { return L10n.tr("打开该画面") }
            return L10n.tr("执行 / 复制 / 粘贴")
        }()

        return HStack(spacing: 14) {
            hintTag("↑↓", label: L10n.tr("选择"))
            hintTag("⏎", label: enterLabel)
            if isBrowserTab {
                hintTag("⌘C", label: L10n.tr("复制链接"))
                hintTag("⌘W", label: L10n.tr("关闭标签页"))
                hintTag("⌘⇧S", label: L10n.tr("归档"))
            }
            if hasFileURL {
                hintTag("⌘⏎", label: L10n.tr("在 Finder 中显示"))
            }
            if isMemory {
                hintTag("⌘⏎", label: L10n.tr("查看全部"))
            }
            if isFile {
                hintTag("⌘⇧C", label: L10n.tr("复制路径"))
            }
            if canPreview {
                hintTag("⌘Y", label: L10n.tr("预览"))
            }
            Spacer()
            hintTag("Esc", label: L10n.tr("关闭"))
        }
        .padding(.horizontal, 18)
        .frame(height: 34)
        .background(.primary.opacity(0.03))
    }

    private func hintTag(_ key: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(.primary.opacity(0.06))
                )
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

private struct CommandPaletteRow: View {
    let item: CommandPaletteItem
    let isSelected: Bool
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let header = item.sectionHeader {
                Text(header)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 3)
            }
            rowBody
        }
    }

    private var rowBody: some View {
        HStack(spacing: 10) {
            rowIcon

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Text(item.badge)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(.primary.opacity(0.06)))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? FeaturePalette.accent.opacity(colorScheme == .dark ? 0.22 : 0.14) : Color.clear)
        )
    }

    @ViewBuilder
    private var rowIcon: some View {
        switch item.icon {
        case .appIcon(let nsImage):
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
        case .symbol(let name, let colorHex):
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(
                        red: Double((colorHex >> 16) & 0xFF) / 255.0,
                        green: Double((colorHex >> 8) & 0xFF) / 255.0,
                        blue: Double(colorHex & 0xFF) / 255.0
                    ))
                Image(systemName: name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 28, height: 28)
        }
    }
}

private struct CommandPaletteVisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

