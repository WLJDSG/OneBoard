import SwiftUI

/// 剪贴板单行视图
struct ClipboardRowView: View {
    let entry: ClipboardEntry
    let onTap: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void
    var onDoubleTap: (() -> Void)? = nil

    @State private var isHovered = false
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            // 类型图标
            typeIcon

            // 内容预览
            contentPreview
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()

            // 操作按钮（悬停时显示）
            actionButtons
                .opacity(isHovered ? 1 : 0)
                .allowsHitTesting(isHovered)
                .disabled(!isHovered)
                .accessibilityHidden(!isHovered)
                .frame(width: 36, alignment: .trailing)

            // 时间
            Text(entry.createdAt.timeAgoDescription)
                .oneBoardFont(.captionSmall)
                .foregroundColor(FeaturePalette.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(rowBackground)
        .overlay(alignment: .leading) {
            if entry.isPinned {
                RoundedRectangle(cornerRadius: 2)
                    .fill(FeaturePalette.accent)
                    .frame(width: 2)
                    .padding(.vertical, 4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onDoubleTap?() }
        .simultaneousGesture(TapGesture(count: 1).onEnded { onTap() })
        .task(id: entry.id) {
            thumbnail = await ClipboardThumbnailCache.image(for: entry)
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }

    // MARK: - Type Icon

    @ViewBuilder
    private var typeIcon: some View {
        if let nsImage = thumbnail {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: OneBoardRadius.sm))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: OneBoardRadius.sm)
                    .fill(FeaturePalette.accent.opacity(0.15))

                Image(systemName: entry.contentTypeEnum == .fileURL ? entry.fileSymbol : entry.contentTypeEnum?.iconName ?? "doc")
                    .oneBoardFont(.callout)
                    .foregroundColor(FeaturePalette.accent)
            }
            .frame(width: 28, height: 28)
        }
    }

    // MARK: - Content Preview

    private var contentPreview: some View {
        VStack(alignment: .leading, spacing: 2) {
            if entry.isPinned {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .oneBoardFont(.captionSmall)
                        .foregroundColor(FeaturePalette.accent)
                    Text(entry.previewText)
                        .oneBoardFont(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundColor(FeaturePalette.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
            } else {
                Text(entry.previewText)
                    .oneBoardFont(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(FeaturePalette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
            }

            if let sourceApp = entry.sourceAppBundleId {
                Text(sourceApp)
                    .oneBoardFont(.captionSmall)
                    .foregroundColor(FeaturePalette.secondary.opacity(0.7))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    // MARK: - Row Background

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: OneBoardRadius.md)
            .fill(backgroundColor)
    }

    private var backgroundColor: Color {
        if entry.isPinned {
            FeaturePalette.accent.opacity(0.06)
        } else if isHovered {
            FeaturePalette.accent.opacity(0.06)
        } else {
            Color.clear
        }
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        HStack(spacing: 6) {
            // 置顶按钮
            Button(action: onPin) {
                Image(systemName: entry.isPinned ? "star.slash" : "star")
                    .oneBoardFont(.caption)
                    .foregroundColor(entry.isPinned ? FeaturePalette.accent : FeaturePalette.secondary)
            }
            .buttonStyle(.plain)
            .help(entry.isPinned ? L10n.tr("取消收藏") : L10n.tr("收藏"))

            // 删除按钮
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .oneBoardFont(.caption)
                    .foregroundColor(OneBoardColors.destructive.opacity(0.7))
            }
            .buttonStyle(.plain)
            .help(L10n.tr("删除"))
        }
    }
}
