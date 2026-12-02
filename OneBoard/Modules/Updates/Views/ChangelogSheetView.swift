import SwiftUI

/// 展示 GitHub Releases 历史更新日志的 Sheet 视图。
struct ChangelogSheetView: View {
    @ObservedObject var coordinator: AppUpdateCoordinator
    @Environment(\.dismiss) private var dismiss

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L10n.tr("更新日志"))
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                Button(L10n.tr("刷新")) {
                    Task { await coordinator.loadChangelogIfNeeded(forceRefresh: true) }
                }
                .buttonStyle(SettingsActionStyle())
                .disabled(coordinator.isLoadingChangelog)

                Button(L10n.tr("关闭")) {
                    dismiss()
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
            }

            if coordinator.isLoadingChangelog && coordinator.releases.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L10n.tr("正在加载更新日志…"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = coordinator.changelogError, coordinator.releases.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button(L10n.tr("重试")) {
                        Task { await coordinator.loadChangelogIfNeeded(forceRefresh: true) }
                    }
                    .buttonStyle(SettingsActionStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if coordinator.releases.isEmpty {
                VStack(spacing: 8) {
                    Text(L10n.tr("暂无发布记录"))
                        .font(.system(size: 13, weight: .medium))
                    Text(L10n.format("当前版本 %@", coordinator.currentVersion.displayString))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(coordinator.releases.enumerated()), id: \.element.id) { index, release in
                            releaseCard(release, isLatest: index == 0)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(24)
        .frame(width: 560, height: 480)
        .background(SettingsBackdrop())
        .environment(\.locale, Locale(identifier: L10n.language))
        .tint(SettingsPalette.accent)
        .task {
            await coordinator.loadChangelogIfNeeded()
        }
    }

    private func releaseCard(_ release: UpdateRelease, isLatest: Bool) -> some View {
        let isInstalled = release.version == coordinator.currentVersion
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(release.version.displayString)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                if isLatest {
                    badge(L10n.tr("最新"), color: SettingsPalette.accent)
                }
                if isInstalled {
                    badge(L10n.tr("当前版本"), color: .green)
                }
                Spacer()
                if let date = release.publishedAt {
                    Text(Self.dateFormatter.string(from: date))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            if release.notes.isEmpty {
                Text(L10n.tr("暂无详细更新说明。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                MarkdownNotesText(markdown: release.notes)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPalette.surface, in: RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: InterfaceMetrics.cardRadius)
                .strokeBorder(SettingsPalette.border)
        )
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}
