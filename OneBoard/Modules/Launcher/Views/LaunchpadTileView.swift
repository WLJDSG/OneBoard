import AppKit
import SwiftUI


struct LaunchpadTileView: View, Equatable {
    struct Props {
        let title: String
        let icon: NSImage?
        let folderPreviewIcons: [NSImage]
    }

    @MainActor
    static func makeProps(viewModel: LaunchpadViewModel, item: LaunchpadItem) -> Props {
        switch item {
        case .app(let bundleID):
            let entry = viewModel.appEntry(for: bundleID)
            return Props(
                title: entry?.localizedName ?? bundleID,
                icon: viewModel.appIcon(for: bundleID),
                folderPreviewIcons: []
            )
        case .folder(let folder):
            let icons = folder.appBundleIDs.prefix(9).compactMap { viewModel.appIcon(for: $0) }
            return Props(
                title: folder.name,
                icon: nil,
                folderPreviewIcons: icons
            )
        }
    }

    let viewModel: LaunchpadViewModel
    let item: LaunchpadItem
    let title: String
    let icon: NSImage?
    let folderPreviewIcons: [NSImage]
    let iconSize: CGFloat
    let isSelected: Bool
    let isMergeHighlighted: Bool
    let onOpenFolder: (LaunchpadFolder) -> Void
    @State private var isHovering = false

    static func == (lhs: LaunchpadTileView, rhs: LaunchpadTileView) -> Bool {
        lhs.item == rhs.item
            && lhs.title == rhs.title
            && lhs.icon === rhs.icon
            && lhs.iconSize == rhs.iconSize
            && lhs.isSelected == rhs.isSelected
            && lhs.isMergeHighlighted == rhs.isMergeHighlighted
            && lhs.folderPreviewIcons.count == rhs.folderPreviewIcons.count
            && zip(lhs.folderPreviewIcons, rhs.folderPreviewIcons).allSatisfy { $0 === $1 }
    }

    var body: some View {
        switch item {
        case .app(let bundleID):
            appTile(bundleID: bundleID)
        case .folder(let folder):
            folderTile(folder: folder)
        }
    }

    private var effectiveHover: Bool {
        isHovering
    }

    private func appTile(bundleID: String) -> some View {
        let folderCorner = max(14, iconSize * 0.23)

        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: folderCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(0.22), .white.opacity(0.11)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: folderCorner, style: .continuous)
                            .strokeBorder(.white.opacity(isMergeHighlighted ? 0.72 : 0), lineWidth: 1.5)
                    )
                    .shadow(color: .black.opacity(isMergeHighlighted ? 0.28 : 0), radius: 8, y: 4)
                    .scaleEffect(isMergeHighlighted ? 1.08 : 0.78)
                    .opacity(isMergeHighlighted ? 1 : 0)

                Group {
                    if let icon {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.white.opacity(0.15))
                    }
                }
                .scaleEffect(isMergeHighlighted ? 0.84 : (isSelected ? 1.07 : (effectiveHover ? 1.05 : 1.0)))
                .shadow(
                    color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.25),
                    radius: isSelected ? 14 : 6,
                    y: isSelected ? 4 : 3
                )
            }
            .frame(width: iconSize, height: iconSize)
            .animation(.easeOut(duration: 0.14), value: effectiveHover)
            .animation(.easeOut(duration: 0.14), value: isSelected)
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isMergeHighlighted)

            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? FeaturePalette.accent : Color.clear)
                )
                .shadow(color: .black.opacity(isSelected ? 0 : 0.35), radius: 2, y: 1)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: 112)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 && viewModel.draggingItemID == nil }
        .onTapGesture {
            viewModel.launchApp(bundleID: bundleID)
        }
        .contextMenu {
            Button(L10n.format("打开 %@", title)) {
                viewModel.launchApp(bundleID: bundleID)
            }
            Button(L10n.tr("在 Finder 中显示")) {
                viewModel.revealInFinder(bundleID: bundleID)
            }
            if viewModel.isAppRunning(bundleID: bundleID) {
                Button(L10n.tr("退出应用")) {
                    viewModel.quitApp(bundleID: bundleID)
                }
            }
            Divider()
            Button(L10n.tr("从启动台隐藏"), role: .destructive) {
                viewModel.hideApp(bundleID: bundleID)
            }
        }
    }

    private func folderTile(folder: LaunchpadFolder) -> some View {
        let gridPadding = max(7, iconSize * 0.11)
        let gridSpacing = max(3, iconSize * 0.055)
        let miniCell = max(10, (iconSize - gridPadding * 2 - gridSpacing * 2) / 3)
        let cornerRadius = max(14, iconSize * 0.23)

        return VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.white.opacity(isMergeHighlighted ? 0.34 : 0.22), .white.opacity(isMergeHighlighted ? 0.18 : 0.11)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(isMergeHighlighted ? 0.85 : 0.36), .white.opacity(isMergeHighlighted ? 0.50 : 0.14)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: isMergeHighlighted ? 2 : 1
                            )
                    )

                VStack(alignment: .leading, spacing: gridSpacing) {
                    ForEach(0..<3, id: \.self) { row in
                        HStack(spacing: gridSpacing) {
                            ForEach(0..<3, id: \.self) { col in
                                let idx = row * 3 + col
                                if idx < folderPreviewIcons.count {
                                    Image(nsImage: folderPreviewIcons[idx])
                                        .resizable()
                                        .interpolation(.high)
                                        .frame(width: miniCell, height: miniCell)
                                        .clipShape(RoundedRectangle(cornerRadius: max(3, miniCell * 0.22), style: .continuous))
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(gridPadding)
            }
            .drawingGroup()
            .frame(width: iconSize, height: iconSize)
            .scaleEffect(isMergeHighlighted ? 1.10 : (isSelected ? 1.07 : (effectiveHover ? 1.05 : 1.0)))
            .shadow(
                color: isSelected ? FeaturePalette.accent.opacity(0.55) : .black.opacity(0.25),
                radius: isSelected ? 14 : 6,
                y: isSelected ? 4 : 3
            )
            .animation(.easeOut(duration: 0.14), value: effectiveHover)
            .animation(.easeOut(duration: 0.14), value: isSelected)
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: isMergeHighlighted)

            Text(title)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(isSelected ? 1.0 : 0.92))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? FeaturePalette.accent : Color.clear)
                )
                .shadow(color: .black.opacity(isSelected ? 0 : 0.35), radius: 2, y: 1)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: 112)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 && viewModel.draggingItemID == nil }
        .onTapGesture {
            onOpenFolder(folder)
        }
        .contextMenu {
            Button(L10n.tr("打开文件夹")) {
                onOpenFolder(folder)
            }
            Button(L10n.tr("重命名文件夹")) {
                onOpenFolder(folder)
                viewModel.requestFolderTitleEdit()
            }
        }
    }
}
