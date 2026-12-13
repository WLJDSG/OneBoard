import AppKit
import SwiftUI

struct AccountAuthBannerState {
    let title: String
    let cancelTitle: String
    let authorizationURL: URL?
    let onCancel: (() -> Void)?
    let codePlaceholder: String?
    let codeSubmitTitle: String
    let isSubmittingCode: Bool
    let onSubmitCode: ((String) -> Void)?

    init(
        title: String,
        cancelTitle: String = L10n.tr("取消"),
        authorizationURL: URL? = nil,
        onCancel: (() -> Void)? = nil,
        codePlaceholder: String? = nil,
        codeSubmitTitle: String = L10n.tr("提交授权码"),
        isSubmittingCode: Bool = false,
        onSubmitCode: ((String) -> Void)? = nil
    ) {
        self.title = title
        self.cancelTitle = cancelTitle
        self.authorizationURL = authorizationURL
        self.onCancel = onCancel
        self.codePlaceholder = codePlaceholder
        self.codeSubmitTitle = codeSubmitTitle
        self.isSubmittingCode = isSubmittingCode
        self.onSubmitCode = onSubmitCode
    }
}

/// Codex、Claude Code 与 Gemini 账号页共用的统一布局模板。
struct AccountSettingsPageTemplate<ExtraActions: View, ListContent: View>: View {
    let accountCount: Int
    let addDisabled: Bool
    let onAdd: () -> Void
    let authBanner: AccountAuthBannerState?
    let pendingMessage: String?
    let errorMessage: String?
    let statusMessage: String?
    let emptyTitle: String
    let emptySubtitle: String
    let emptyIcon: String
    @ViewBuilder let extraActions: () -> ExtraActions
    @ViewBuilder let listContent: () -> ListContent

    init(
        accountCount: Int,
        addDisabled: Bool = false,
        onAdd: @escaping () -> Void,
        authBanner: AccountAuthBannerState? = nil,
        pendingMessage: String? = nil,
        errorMessage: String? = nil,
        statusMessage: String? = nil,
        emptyTitle: String,
        emptySubtitle: String = "点击右上角“添加账号”在浏览器中登录",
        emptyIcon: String,
        @ViewBuilder extraActions: @escaping () -> ExtraActions,
        @ViewBuilder listContent: @escaping () -> ListContent
    ) {
        self.accountCount = accountCount
        self.addDisabled = addDisabled
        self.onAdd = onAdd
        self.authBanner = authBanner
        self.pendingMessage = pendingMessage
        self.errorMessage = errorMessage
        self.statusMessage = statusMessage
        self.emptyTitle = emptyTitle
        self.emptySubtitle = emptySubtitle
        self.emptyIcon = emptyIcon
        self.extraActions = extraActions
        self.listContent = listContent
    }

    init(
        accountCount: Int,
        addDisabled: Bool = false,
        onAdd: @escaping () -> Void,
        authBanner: AccountAuthBannerState? = nil,
        pendingMessage: String? = nil,
        errorMessage: String? = nil,
        statusMessage: String? = nil,
        emptyTitle: String,
        emptySubtitle: String = "点击右上角“添加账号”在浏览器中登录",
        emptyIcon: String,
        @ViewBuilder listContent: @escaping () -> ListContent
    ) where ExtraActions == EmptyView {
        self.init(
            accountCount: accountCount,
            addDisabled: addDisabled,
            onAdd: onAdd,
            authBanner: authBanner,
            pendingMessage: pendingMessage,
            errorMessage: errorMessage,
            statusMessage: statusMessage,
            emptyTitle: emptyTitle,
            emptySubtitle: emptySubtitle,
            emptyIcon: emptyIcon,
            extraActions: { EmptyView() },
            listContent: listContent
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(L10n.format("已保存 %@ 个账号", String(describing: accountCount)))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
                extraActions()
                Button(action: {
                    onAdd()
                }) {
                    Label(L10n.tr("添加账号"), systemImage: "plus")
                }
                .buttonStyle(SettingsActionStyle(prominent: true))
                .disabled(addDisabled)
            }
            .padding(.horizontal, InterfaceMetrics.pageInset)

            SettingsForm {
                if let banner = authBanner {
                    Section {
                        AccountAuthBannerView(state: banner)
                    }
                }

                if let pendingMessage {
                    Section {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(pendingMessage)
                            Spacer()
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundColor(OneBoardColors.warning)
                            .textSelection(.enabled)
                    }
                }

                Section {
                    if accountCount == 0 {
                        FeatureEmptyState(
                            title: L10n.tr(emptyTitle),
                            subtitle: L10n.tr(emptySubtitle),
                            icon: emptyIcon
                        )
                    } else {
                        listContent()
                    }
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(SettingsPalette.muted)
                    .padding(.horizontal, InterfaceMetrics.pageInset)
            }
        }
    }
}

/// Codex、Claude Code、Gemini/Antigravity 共用的授权等待条：
/// 展示授权链接，并在 CLI 需要粘贴授权码时提供输入框。
struct AccountAuthBannerView: View {
    let state: AccountAuthBannerState
    @State private var authCode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(state.title)
                    .font(.callout)
                    .foregroundColor(SettingsPalette.muted)
                Spacer()
                if let onCancel = state.onCancel {
                    Button(state.cancelTitle) {
                        authCode = ""
                        onCancel()
                    }
                }
            }
            if let url = state.authorizationURL {
                HStack(spacing: 8) {
                    Text(url.absoluteString)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(.caption.monospaced())
                        .foregroundColor(SettingsPalette.muted)
                    Button(L10n.tr("在浏览器中打开")) {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(SettingsActionStyle())
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.tr("复制授权链接"))
                }
            }
            if let codePlaceholder = state.codePlaceholder,
               let onSubmitCode = state.onSubmitCode {
                HStack(spacing: 8) {
                    TextField(codePlaceholder, text: $authCode)
                        .textFieldStyle(.roundedBorder)
                        .disabled(state.isSubmittingCode)
                        .onSubmit { submit(onSubmitCode) }
                    Button(state.codeSubmitTitle) {
                        submit(onSubmitCode)
                    }
                    .disabled(
                        state.isSubmittingCode
                            || authCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }

    private func submit(_ onSubmitCode: (String) -> Void) {
        let trimmed = authCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !state.isSubmittingCode, !trimmed.isEmpty else { return }
        let submitted = authCode
        authCode = ""
        onSubmitCode(submitted)
    }
}
