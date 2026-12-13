import AppKit
import SwiftUI

struct GeminiOAuthAccountView: View {
    @ObservedObject var viewModel: GeminiAccountViewModel
    let onClose: () -> Void
    var onAuthorized: ((UUID) -> Void)? = nil

    @State private var email: String

    init(
        viewModel: GeminiAccountViewModel,
        initialEmail: String = "",
        onClose: @escaping () -> Void,
        onAuthorized: ((UUID) -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.onClose = onClose
        self.onAuthorized = onAuthorized
        _email = State(initialValue: initialEmail)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(L10n.tr("添加 Gemini 账号"), systemImage: "person.crop.circle.badge.plus")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                FeaturePanelIconButton(icon: "xmark", title: L10n.tr("关闭"), action: close)
            }

            SettingsForm(inset: 0) {
                Section(L10n.tr("待授权账号")) {
                    LabeledContent(L10n.tr("Google 账号邮箱")) {
                        TextField(L10n.tr("可选，留空则自动识别授权邮箱"), text: $email).labelsHidden()
                    }
                    .textContentType(.emailAddress)
                    .disabled(viewModel.isAuthorizing)
                }

                Section {
                    Text(L10n.tr("点击下方按钮后，在浏览器中完成 Google 账号 OAuth 授权。密码和两步验证只在 Google 官方页面输入，凭据仅保存在本机 OneBoard 数据库中。"))
                        .font(.callout)
                        .foregroundColor(SettingsPalette.muted)

                    Button {
                        Task {
                            if await viewModel.authorizeAccount(email: email) {
                                if let id = viewModel.lastAuthorizedAccountID { onAuthorized?(id) }
                                onClose()
                            }
                        }
                    } label: {
                        HStack {
                            if viewModel.isAuthorizing {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "globe")
                            }
                            Text(viewModel.isAuthorizing ? L10n.tr("等待浏览器授权…") : L10n.tr("在浏览器中打开"))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(SettingsActionStyle(prominent: true))
                    .controlSize(.large)
                    .disabled(viewModel.isAuthorizing)

                    if let url = viewModel.authorizationURL {
                        LabeledContent(L10n.tr("授权链接")) {
                            HStack(spacing: 8) {
                                Text(url.absoluteString)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .font(.caption.monospaced())
                                    .foregroundColor(SettingsPalette.muted)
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
                    }
                } header: {
                    Text(L10n.tr("OAuth 授权"))
                }
            }

            if let status = viewModel.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundColor(SettingsPalette.muted)
            }

            HStack {
                Spacer()
                Button(viewModel.isAuthorizing ? L10n.tr("取消授权") : L10n.tr("取消"), action: close)
            }
        }
        .padding(24)
        .background(SettingsBackdrop())
        .textFieldStyle(.roundedBorder)
        .tint(SettingsPalette.accent)
        .frame(width: 560, height: 430)
        .onDisappear {
            if viewModel.isAuthorizing {
                viewModel.cancelAuthorization()
            }
        }
    }

    private func close() {
        if viewModel.isAuthorizing {
            viewModel.cancelAuthorization()
        }
        onClose()
    }
}
