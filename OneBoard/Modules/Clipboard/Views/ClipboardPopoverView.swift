import SwiftUI

/// 剪贴板面板

struct ClipboardPopoverView: View {
    @AppStorage(Constants.UserDefaultsKeys.retentionDays) private var retentionDays = Constants.defaultRetentionDays
    @StateObject private var viewModel = ClipboardListViewModel()

    @State private var showTemplates = false

    var body: some View {
        VStack(spacing: 0) {
            FeaturePanelHeader(title: L10n.tr("剪贴板"), subtitle: L10n.tr("分类筛选 · 点击预览 · 复制或粘贴"), icon: "doc.on.clipboard") {
                Button(showTemplates ? L10n.tr("返回历史") : L10n.tr("常用模板")) { showTemplates.toggle() }
            }

            // Search
            ClipboardSearchBar(
                searchText: $viewModel.searchText,
                onSearch: { Task { await viewModel.performSearch() } },
                onClear: { viewModel.clearSearch() }
            )
            .padding(.horizontal, InterfaceMetrics.panelInset)
            .padding(.vertical, 8)

            // List
            if showTemplates {
                ClipboardTemplatesView(clipboard: viewModel, search: viewModel.searchText)
            } else {
                ClipboardBrowserView(viewModel: viewModel)
            }

            if let error = viewModel.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }

            // Status bar
            HStack {
                Text(L10n.format("%@ 条记录", String(describing: viewModel.entries.count)))
                    .font(.system(size: 11))
                    .foregroundColor(FeaturePalette.secondary)
                Spacer()
                Text(retentionDays < 0 ? L10n.tr("永久保留") : "保留 \(retentionDays) 天")
                    .font(.system(size: 11))
                    .foregroundColor(FeaturePalette.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 720, minHeight: 480)
        .featurePanelStyle()
        .task { await viewModel.loadEntries() }
    }
}
